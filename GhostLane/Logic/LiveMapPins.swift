import Foundation

/// A pin on the live Drive map: the saved route's start and destination, checkpoints,
/// segment ends, and this phone's user markers along the route.
///
/// Pure Foundation. The view feeds this list into the SwiftUI `Map` content; nothing
/// here is computed on the location-callback hot path.
struct LiveMapPin: Equatable, Identifiable {
    enum Kind: Equatable, Hashable {
        case start
        case destination
        case checkpoint
        case segmentStart
        case segmentEnd
        case marker(MarkerTag)
    }

    var id: String
    var title: String
    var kind: Kind
    var latitude: Double
    var longitude: Double
    /// 1 for route pins, pinned markers and pattern pins; 0.45 for a recent one-off marker.
    var opacity: Double = 1
    /// Small capsule above a marker pin: "Today", "1d ago", "2d ago" or a pattern count "3×".
    /// nil for route pins and pinned markers.
    var caption: String? = nil
    /// VoiceOver text for a marker pin, e.g. "Police marker, 1 day ago, faded".
    var accessibilityText: String? = nil

    var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }

    /// SF Symbol, matching the summary map (`HeatmapMapPin` in DriveDetailView).
    var systemImage: String { kind.systemImage }

    /// RGB 0…1. Police red is only used for a Police-tag marker.
    var tintRGB: (r: Double, g: Double, b: Double) { kind.tintRGB }
}

extension LiveMapPin.Kind {
    var systemImage: String {
        switch self {
        case .start: return "flag.fill"
        case .destination: return "flag.checkered"
        case .checkpoint: return "mappin"
        case .segmentStart, .segmentEnd: return "mappin.circle.fill"
        case .marker(let tag): return tag.systemImage
        }
    }

    var tintRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .start, .checkpoint, .segmentEnd: return (0.49, 0.96, 0.88)
        case .destination, .segmentStart: return (0.45, 0.95, 0.60)
        case .marker(let tag): return tag.tintRGB
        }
    }

    var isMarker: Bool {
        if case .marker = self { return true }
        return false
    }
}

enum LiveMapPins {
    /// Two route pins this close are treated as the same spot (the earlier, higher-priority one is kept).
    static let dedupeMeters: Double = 20
    /// A saved marker is "along the route" if it sits this close to the start, the end, a checkpoint,
    /// the start–end chord, or the usual path.
    static let alongRouteMeters: Double = 400
    /// Cap on user markers so a long history stays lightweight on the follow-camera.
    static let maxReports: Int = 50

    struct Checkpoint: Equatable {
        var id: UUID
        var name: String
        var point: GeoPoint
    }

    struct Segment: Equatable {
        var id: UUID
        var name: String
        var start: GeoPoint
        var end: GeoPoint
    }

    struct Report: Equatable {
        var id: UUID
        var point: GeoPoint
        var timestamp: Date
        var tag: MarkerTag = .police
        var isPinned: Bool = false
    }

    /// Build the live-map pin list. Start and destination (when provided) are always included
    /// and are never dropped by deduping. User markers are first classified by
    /// `markerVisibility` (pinned, pattern, recent one-off, or hidden; expired ones are hidden,
    /// not deleted). Of the shown ones, markers placed at or after `driveStartedAt` are always
    /// included; older ones only if they lie along the route. User markers are not merged away
    /// into a route pin.
    static func build(start: GeoPoint?,
                      end: GeoPoint?,
                      checkpoints: [Checkpoint] = [],
                      segments: [Segment] = [],
                      reports: [Report] = [],
                      driveStartedAt: Date? = nil,
                      usualPath: [GeoPoint] = [],
                      now: Date = Date(),
                      calendar: Calendar = .current) -> [LiveMapPin] {
        var pins: [LiveMapPin] = []

        if let start {
            pins.append(LiveMapPin(id: "start", title: "Start", kind: .start,
                                   latitude: start.latitude, longitude: start.longitude))
        }
        if let end {
            pins.append(LiveMapPin(id: "end", title: "End", kind: .destination,
                                   latitude: end.latitude, longitude: end.longitude))
        }

        for cp in checkpoints {
            let pin = LiveMapPin(id: "cp-\(cp.id.uuidString)", title: cp.name, kind: .checkpoint,
                                 latitude: cp.point.latitude, longitude: cp.point.longitude)
            if !overlapsRoute(pin.point, in: pins) {
                pins.append(pin)
            }
        }

        for seg in segments {
            let startPin = LiveMapPin(id: "seg-start-\(seg.id.uuidString)",
                                      title: seg.name, kind: .segmentStart,
                                      latitude: seg.start.latitude, longitude: seg.start.longitude)
            if !overlapsRoute(startPin.point, in: pins) {
                pins.append(startPin)
            }
            let endPin = LiveMapPin(id: "seg-end-\(seg.id.uuidString)",
                                    title: seg.name, kind: .segmentEnd,
                                    latitude: seg.end.latitude, longitude: seg.end.longitude)
            if !overlapsRoute(endPin.point, in: pins) {
                pins.append(endPin)
            }
        }

        let classified = markerVisibility(markers: reports, now: now, calendar: calendar)
            .filter { $0.isShown }
        let along = classified.filter { entry in
            if let started = driveStartedAt, entry.timestamp >= started { return true }
            return isAlongRoute(entry.point, start: start, end: end,
                                checkpoints: checkpoints, usualPath: usualPath)
        }
        // Pinned and pattern pins win the cap and the dedupe over faded one-offs; newest first within each.
        .sorted { a, b in
            if a.visibility.isFullOpacity != b.visibility.isFullOpacity {
                return a.visibility.isFullOpacity
            }
            return a.timestamp > b.timestamp
        }

        var reportPins: [LiveMapPin] = []
        for entry in along {
            if reportPins.count >= maxReports { break }
            if reportPins.contains(where: { $0.point.distance(to: entry.point) < dedupeMeters }) {
                continue
            }
            reportPins.append(LiveMapPin(id: "marker-\(entry.id.uuidString)",
                                         title: entry.tag.displayName,
                                         kind: .marker(entry.tag),
                                         latitude: entry.point.latitude,
                                         longitude: entry.point.longitude,
                                         opacity: entry.visibility.opacity,
                                         caption: entry.visibility.caption,
                                         accessibilityText: entry.accessibilityText))
        }
        pins.append(contentsOf: reportPins)
        return pins
    }

    // MARK: - Marker visibility (live map only)

    /// Markers of the same tag within this distance of each other (single linkage) form a cluster.
    static let patternRadiusMeters: Double = 150
    /// A cluster is a pattern when its markers were logged on at least this many calendar days.
    static let patternMinimumDays: Int = 2
    /// A non-pinned one-off shows on the live map while it is 0, 1 or 2 calendar days old.
    static let recentDays: Int = 3
    /// Opacity of a recent one-off marker.
    static let recentOpacity: Double = 0.45

    enum MarkerVisibility: Equatable {
        case pinned
        case pattern(count: Int)
        case recent(daysAgo: Int)
        case hidden

        var isShown: Bool { self != .hidden }

        var isFullOpacity: Bool {
            switch self {
            case .pinned, .pattern: return true
            case .recent, .hidden: return false
            }
        }

        var opacity: Double {
            switch self {
            case .pinned, .pattern: return 1
            case .recent: return LiveMapPins.recentOpacity
            case .hidden: return 0
            }
        }

        /// Capsule text above the pin.
        var caption: String? {
            switch self {
            case .pinned, .hidden: return nil
            case .pattern(let count): return "\(count)\u{00D7}"
            case .recent(let daysAgo): return daysAgo <= 0 ? "Today" : "\(daysAgo)d ago"
            }
        }
    }

    /// One classified live-map marker. For a pattern, `id`, `point` and `timestamp` are the
    /// newest marker in the cluster and `memberIDs` lists every marker it covers.
    struct ClassifiedMarker: Equatable {
        var id: UUID
        var point: GeoPoint
        var tag: MarkerTag
        var timestamp: Date
        var visibility: MarkerVisibility
        var memberIDs: [UUID]

        var isShown: Bool { visibility.isShown }

        /// VoiceOver text, e.g. "Police marker, 1 day ago, faded".
        var accessibilityText: String {
            let name = "\(tag.displayName) marker"
            switch visibility {
            case .pinned: return "\(name), pinned"
            case .pattern(let count): return "\(name), pattern, \(count) sightings"
            case .recent(let daysAgo):
                switch daysAgo {
                case ...0: return "\(name), today, faded"
                case 1: return "\(name), 1 day ago, faded"
                default: return "\(name), \(daysAgo) days ago, faded"
                }
            case .hidden: return "\(name), hidden"
            }
        }
    }

    /// Key that decides "same tag" for clustering. Presets compare by case; custom markers
    /// compare by label, trimmed and case/diacritic-insensitive ("School" == " school ").
    static func patternKey(_ tag: MarkerTag) -> String {
        if let label = tag.customLabel {
            let folded = label.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            return "custom:" + folded
        }
        return tag.storageRaw
    }

    /// Whole calendar days from the day `date` was logged to the day of `now`
    /// (0 = today, 1 = yesterday), using `calendar.startOfDay`. A future date counts as today.
    static func calendarDaysAgo(_ date: Date, now: Date, calendar: Calendar) -> Int {
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return max(0, days)
    }

    /// Classify markers for the live Drive map. Pure; `now` and `calendar` are injected.
    ///
    /// 1. Expired markers (`MarkerExpiry.isVisible` false) are `.hidden` and never cluster.
    /// 2. The rest are clustered per `patternKey` with single linkage at `patternRadiusMeters`.
    ///    A cluster of 2+ markers spanning `patternMinimumDays`+ calendar days becomes one
    ///    `.pattern(count:)` entry at its newest marker (covering any pinned member).
    /// 3. Remaining markers: pinned → `.pinned`; 0…2 calendar days old → `.recent(daysAgo:)`;
    ///    older → `.hidden`.
    ///
    /// Every input marker is either returned once or listed in exactly one pattern's `memberIDs`.
    /// Output order: patterns first (newest first), then the rest in input order.
    static func markerVisibility(markers: [Report], now: Date, calendar: Calendar) -> [ClassifiedMarker] {
        var expired: [Report] = []
        var live: [Report] = []
        for m in markers {
            if MarkerExpiry.isVisible(pinned: m.isPinned, timestamp: m.timestamp, now: now) {
                live.append(m)
            } else {
                expired.append(m)
            }
        }

        // Single-linkage clusters within each tag key (union-find over close pairs).
        var parent = Array(live.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        let keys = live.map { patternKey($0.tag) }
        for i in live.indices {
            for j in live.indices where j > i && keys[i] == keys[j] {
                if live[i].point.distance(to: live[j].point) <= patternRadiusMeters {
                    let ri = root(i), rj = root(j)
                    if ri != rj { parent[rj] = ri }
                }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in live.indices { groups[root(i), default: []].append(i) }

        var covered = Set<UUID>()
        var patterns: [ClassifiedMarker] = []
        for members in groups.values where members.count >= 2 {
            let days = Set(members.map { calendar.startOfDay(for: live[$0].timestamp) })
            guard days.count >= patternMinimumDays else { continue }
            let newest = members.max { a, b in
                if live[a].timestamp != live[b].timestamp { return live[a].timestamp < live[b].timestamp }
                return live[a].id.uuidString < live[b].id.uuidString
            }!
            let rep = live[newest]
            let ids = members.map { live[$0].id }
            covered.formUnion(ids)
            patterns.append(ClassifiedMarker(id: rep.id, point: rep.point, tag: rep.tag,
                                             timestamp: rep.timestamp,
                                             visibility: .pattern(count: members.count),
                                             memberIDs: ids))
        }
        patterns.sort { a, b in
            if a.timestamp != b.timestamp { return a.timestamp > b.timestamp }
            return a.id.uuidString < b.id.uuidString
        }

        var result = patterns
        for m in markers where !covered.contains(m.id) {
            let visibility: MarkerVisibility
            if expired.contains(where: { $0.id == m.id }) {
                visibility = .hidden
            } else if m.isPinned {
                visibility = .pinned
            } else {
                let days = calendarDaysAgo(m.timestamp, now: now, calendar: calendar)
                visibility = days < recentDays ? .recent(daysAgo: days) : .hidden
            }
            result.append(ClassifiedMarker(id: m.id, point: m.point, tag: m.tag,
                                           timestamp: m.timestamp, visibility: visibility,
                                           memberIDs: [m.id]))
        }
        return result
    }

    static func isAlongRoute(_ point: GeoPoint,
                             start: GeoPoint?,
                             end: GeoPoint?,
                             checkpoints: [Checkpoint] = [],
                             usualPath: [GeoPoint] = []) -> Bool {
        if let start, start.distance(to: point) <= alongRouteMeters { return true }
        if let end, end.distance(to: point) <= alongRouteMeters { return true }
        for cp in checkpoints where cp.point.distance(to: point) <= alongRouteMeters {
            return true
        }
        if let start, let end,
           GeoPoint.closestPoint(onSegmentFrom: start, to: end, target: point).distance <= alongRouteMeters {
            return true
        }
        if distanceToPath(point, path: usualPath).map({ $0 <= alongRouteMeters }) == true {
            return true
        }
        return false
    }

    // MARK: - Internals

    private static func overlapsRoute(_ point: GeoPoint, in pins: [LiveMapPin]) -> Bool {
        pins.contains { !$0.kind.isMarker && $0.point.distance(to: point) < dedupeMeters }
    }

    private static func distanceToPath(_ point: GeoPoint, path: [GeoPoint]) -> Double? {
        guard let first = path.first else { return nil }
        if path.count == 1 { return first.distance(to: point) }
        var best = Double.greatestFiniteMagnitude
        for (a, b) in zip(path, path.dropFirst()) {
            let d = GeoPoint.closestPoint(onSegmentFrom: a, to: b, target: point).distance
            if d < best { best = d }
        }
        return best
    }
}
