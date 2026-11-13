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
    /// 1 for route pins, and for fresh or pinned markers; unpinned markers fade as they age.
    var opacity: Double = 1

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
    /// and are never dropped by deduping. Markers placed at or after `driveStartedAt` are always
    /// included if still visible; older ones only if they lie along the route. Expired unpinned
    /// markers are filtered out (not deleted). User markers are not merged away into a route pin.
    static func build(start: GeoPoint?,
                      end: GeoPoint?,
                      checkpoints: [Checkpoint] = [],
                      segments: [Segment] = [],
                      reports: [Report] = [],
                      driveStartedAt: Date? = nil,
                      usualPath: [GeoPoint] = [],
                      now: Date = Date()) -> [LiveMapPin] {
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

        let visible = reports.filter {
            MarkerExpiry.isVisible(pinned: $0.isPinned, timestamp: $0.timestamp, now: now)
        }
        let along = visible.filter { report in
            if let started = driveStartedAt, report.timestamp >= started { return true }
            return isAlongRoute(report.point, start: start, end: end,
                                checkpoints: checkpoints, usualPath: usualPath)
        }
        .sorted { $0.timestamp > $1.timestamp }

        var reportPins: [LiveMapPin] = []
        for report in along {
            if reportPins.count >= maxReports { break }
            if reportPins.contains(where: { $0.point.distance(to: report.point) < dedupeMeters }) {
                continue
            }
            let opacity = MarkerExpiry.opacity(pinned: report.isPinned,
                                               timestamp: report.timestamp,
                                               now: now)
            reportPins.append(LiveMapPin(id: "marker-\(report.id.uuidString)",
                                         title: report.tag.displayName,
                                         kind: .marker(report.tag),
                                         latitude: report.point.latitude,
                                         longitude: report.point.longitude,
                                         opacity: opacity))
        }
        pins.append(contentsOf: reportPins)
        return pins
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
