import Foundation

/// A pin on the live Drive map: the saved route's start and destination, checkpoints,
/// segment ends, and this phone's police reports along the route.
///
/// Pure Foundation. The view feeds this list into the SwiftUI `Map` content; nothing
/// here is computed on the location-callback hot path.
struct LiveMapPin: Equatable, Identifiable {
    enum Kind: Equatable {
        case start
        case destination
        case checkpoint
        case segmentStart
        case segmentEnd
        case police
    }

    var id: String
    var title: String
    var kind: Kind
    var latitude: Double
    var longitude: Double

    var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }

    /// SF Symbol, matching the summary map (`HeatmapMapPin` in DriveDetailView).
    var systemImage: String { kind.systemImage }

    /// RGB 0…1, matching the summary map and `Theme`. Police red is only used for `.police`.
    var tintRGB: (r: Double, g: Double, b: Double) { kind.tintRGB }
}

extension LiveMapPin.Kind {
    var systemImage: String {
        switch self {
        case .start: return "flag.fill"
        case .destination: return "flag.checkered"
        case .checkpoint: return "mappin"
        case .segmentStart, .segmentEnd: return "mappin.circle.fill"
        case .police: return "exclamationmark.shield.fill"
        }
    }

    /// Same tints as the summary's start flag (`Theme.accent`), finish pin (`Theme.good`),
    /// and Reports-tab police marker (`Theme.warning`).
    var tintRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .start, .checkpoint, .segmentEnd: return (0.49, 0.96, 0.88)
        case .destination, .segmentStart: return (0.45, 0.95, 0.60)
        case .police: return (1.00, 0.36, 0.45)
        }
    }
}

enum LiveMapPins {
    /// Two route pins this close are treated as the same spot (the earlier, higher-priority one is kept).
    static let dedupeMeters: Double = 20
    /// A saved report is "along the route" if it sits this close to the start, the end, a checkpoint,
    /// the start–end chord, or the usual path.
    static let alongRouteMeters: Double = 400
    /// Cap on police markers so a long history stays lightweight on the follow-camera.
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
    }

    /// Build the live-map pin list. Start and destination (when provided) are always included
    /// and are never dropped by deduping. Reports placed at or after `driveStartedAt` are always
    /// included; older ones only if they lie along the route. Police reports are not merged
    /// away into a route pin.
    static func build(start: GeoPoint?,
                      end: GeoPoint?,
                      checkpoints: [Checkpoint] = [],
                      segments: [Segment] = [],
                      reports: [Report] = [],
                      driveStartedAt: Date? = nil,
                      usualPath: [GeoPoint] = []) -> [LiveMapPin] {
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

        let along = reports.filter { report in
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
            reportPins.append(LiveMapPin(id: "police-\(report.id.uuidString)",
                                         title: "Police",
                                         kind: .police,
                                         latitude: report.point.latitude,
                                         longitude: report.point.longitude))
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
        pins.contains { $0.kind != .police && $0.point.distance(to: point) < dedupeMeters }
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
