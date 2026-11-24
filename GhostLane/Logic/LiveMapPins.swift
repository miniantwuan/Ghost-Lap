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

    /// Destination pin for a live session, or `nil` when `end` is not a real destination.
    ///
    /// Loop routes, Walk/Run lap routes, track circuits, and an end at the loop center
    /// or on the start/finish line are omitted — those planted an End flag mid-loop on
    /// live Walk/Run laps (App Store 03-walk-lap on df0cc04). Point-to-point routes keep
    /// their End pin. Saved summaries should call `build` with `end` directly and skip
    /// this filter.
    static func liveDestination(start: GeoPoint?,
                                end: GeoPoint?,
                                layout: TrackLayout? = nil,
                                radius: Double = 250) -> GeoPoint? {
        guard let end else { return nil }
        guard showsLiveDestination(start: start, end: end, layout: layout, radius: radius) else {
            return nil
        }
        return end
    }

    /// True when a live map should draw `end` as a destination pin.
    static func showsLiveDestination(start: GeoPoint?,
                                     end: GeoPoint,
                                     layout: TrackLayout? = nil,
                                     radius: Double = 250) -> Bool {
        // A track circuit or Walk/Run lap line is not a point-to-point destination.
        // An end on the start/finish line (or at a loop's center, caught below) is the
        // same: it is not a separate place to drive to.
        if let layout {
            if isWithinStartFinishArea(end, line: layout.startFinish) { return false }
            return false
        }
        if let start {
            let geometry = RouteGeometry(start: start, end: end, radius: max(radius, 100))
            if DrivePolicy().isLoop(geometry) { return false }
        }
        return true
    }

    /// True when `point` sits on or next to the start/finish line (the line itself plus
    /// the Walk/Run end pad), so it is not a separate destination.
    static func isWithinStartFinishArea(_ point: GeoPoint, line: TrackLine) -> Bool {
        let pad = LineCrossingPolicy.walkLap.endBufferMeters
        let corridor = max(line.widthMeters / 2, 10) + pad
        return GeoPoint.closestPoint(onSegmentFrom: line.a, to: line.b, target: point).distance <= corridor
    }

    /// Build the live-map pin list. Start and destination (when provided) are always included
    /// and are never dropped by deduping. User markers are first classified by
    /// `markerVisibility` against the analyzer's `patterns` (pinned, active pattern, recent
    /// one-off, or hidden; unpinned markers older than 90 days are hidden, not deleted). Of the shown ones, markers placed at or after `driveStartedAt` are always
    /// included; older ones only if they lie along the route. User markers are not merged away
    /// into a route pin.
    static func build(start: GeoPoint?,
                      end: GeoPoint?,
                      checkpoints: [Checkpoint] = [],
                      segments: [Segment] = [],
                      reports: [Report] = [],
                      patterns: [SightingPattern] = [],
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

        let classified = markerVisibility(markers: reports, patterns: patterns,
                                          now: now, calendar: calendar)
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
    /// newest marker of the analyzer cluster and `memberIDs` lists every marker it covers.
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

    /// Whole calendar days from the day `date` was logged to the day of `now`
    /// (0 = today, 1 = yesterday), using `calendar.startOfDay`. A future date counts as today.
    static func calendarDaysAgo(_ date: Date, now: Date, calendar: Calendar) -> Int {
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return max(0, days)
    }

    /// Classify markers for the live Drive map. Pure; `patterns`, `now` and `calendar` are injected.
    ///
    /// `patterns` come from `SightingAnalyzer.patterns` (the same list the Markers tab and the
    /// spoken warnings use); there is no second clustering rule here.
    ///
    /// 1. Unpinned markers past 90 days (`MarkerExpiry.isVisible` false) are hidden as their
    ///    own pin, but they still belong to a pattern pin and still count in its `memberIDs`.
    ///    Pinned markers stay visible even after 90 days.
    /// 2. A pattern whose weekday/time window is active now (`SightingAnalyzer.isActive`, the same
    ///    test and lead/trail minutes as the warnings) becomes one `.pattern(count:)` entry at the
    ///    newest map-visible member, covering every member (hidden and pinned included). Its tag
    ///    must match the members' tag. A pattern with no map-visible member is not pinned on
    ///    the drive map; it still lives in the analyzer's pattern list.
    /// 3. Every other marker: pinned → `.pinned`; 0…2 calendar days old → `.recent(daysAgo:)`;
    ///    older or past 90 days → `.hidden`. A member of a pattern that isn't active now lands
    ///    here by its age and pin state.
    ///
    /// Every input marker is either returned once or listed in exactly one pattern's `memberIDs`.
    /// Output order: patterns first (newest first), then the rest in input order.
    static func markerVisibility(markers: [Report],
                                 patterns: [SightingPattern],
                                 now: Date,
                                 calendar: Calendar) -> [ClassifiedMarker] {
        let mapVisibleIDs = Set(markers.filter {
            MarkerExpiry.isVisible(pinned: $0.isPinned, timestamp: $0.timestamp, now: now)
        }.map(\.id))

        var covered = Set<UUID>()
        var patternEntries: [ClassifiedMarker] = []
        for pattern in patterns where SightingAnalyzer.isActive(pattern, at: now, calendar: calendar) {
            let ids = Set(pattern.memberIDs)
            let members = markers.filter {
                ids.contains($0.id) && !covered.contains($0.id) && $0.tag == pattern.tag
            }
            let visibleMembers = members.filter { mapVisibleIDs.contains($0.id) }
            guard members.count >= 2, !visibleMembers.isEmpty else { continue }
            let newest = visibleMembers.max { a, b in
                if a.timestamp != b.timestamp { return a.timestamp < b.timestamp }
                return a.id.uuidString < b.id.uuidString
            }!
            let memberIDs = members.map(\.id)
            covered.formUnion(memberIDs)
            patternEntries.append(ClassifiedMarker(id: newest.id, point: newest.point, tag: newest.tag,
                                                   timestamp: newest.timestamp,
                                                   visibility: .pattern(count: members.count),
                                                   memberIDs: memberIDs))
        }
        patternEntries.sort { a, b in
            if a.timestamp != b.timestamp { return a.timestamp > b.timestamp }
            return a.id.uuidString < b.id.uuidString
        }

        var result = patternEntries
        for m in markers where !covered.contains(m.id) {
            let visibility: MarkerVisibility
            if !mapVisibleIDs.contains(m.id) {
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
