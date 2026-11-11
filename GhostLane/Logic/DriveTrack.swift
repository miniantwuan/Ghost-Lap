import Foundation

/// How we color a drive's path from slow to fast (miles per hour).
enum SpeedBucket: Int, CaseIterable, Comparable, Sendable {
    case crawl = 0   // under 5 mph
    case slow = 1    // 5 to 15
    case moderate = 2 // 15 to 30
    case steady = 3  // 30 to 45
    case brisk = 4   // 45 to 60
    case fast = 5    // 60+

    static func < (lhs: SpeedBucket, rhs: SpeedBucket) -> Bool { lhs.rawValue < rhs.rawValue }

    static let metersPerSecondToMph = 3600.0 / RouteDistance.metersPerMile

    static func mph(fromMetersPerSecond mps: Double) -> Double {
        mps * metersPerSecondToMph
    }

    static func from(mph: Double) -> SpeedBucket {
        switch mph {
        case ..<5: return .crawl
        case ..<15: return .slow
        case ..<30: return .moderate
        case ..<45: return .steady
        case ..<60: return .brisk
        default: return .fast
        }
    }

    static func from(metersPerSecond mps: Double) -> SpeedBucket {
        from(mph: mph(fromMetersPerSecond: mps))
    }

    /// sRGB 0...1, slow (red) → fast (mint). Keep in sync with the map stroke colors.
    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .crawl: return (0.72, 0.14, 0.20)
        case .slow: return (0.95, 0.40, 0.20)
        case .moderate: return (0.98, 0.72, 0.20)
        case .steady: return (0.85, 0.88, 0.25)
        case .brisk: return (0.45, 0.88, 0.40)
        case .fast: return (0.49, 0.96, 0.88)
        }
    }
}

/// One contiguous stretch of a drive that shares a speed bucket (for a heatmap polyline).
struct HeatmapStroke: Equatable, Identifiable {
    let id: Int
    let points: [GeoPoint]
    let bucket: SpeedBucket
}

struct DriveTrackStats: Equatable {
    var distanceMeters: Double
    var duration: TimeInterval
    var averageSpeedMps: Double?
    var topSpeedMps: Double?
}

/// Result of this run against the route's ghost (other countable drives).
enum GhostStanding: Equatable {
    /// This is the first countable run.
    case firstGhost
    /// This run is the new ghost; `delta` is vs the previous best (negative = faster).
    case newGhost(delta: TimeInterval)
    /// This run is not the ghost; `delta` is vs the current ghost (negative = faster).
    case versusGhost(delta: TimeInterval)
    /// Saved but not ghost-eligible.
    case notCounted
    case none
}

/// Path stats, speed fallback, heatmap buckets, and vs-ghost copy.
enum DriveTrack {
    /// GPS speed if it is finite and not negative; otherwise distance / time between the two samples.
    static func resolvedSpeed(from a: BreadcrumbPoint, to b: BreadcrumbPoint) -> Double? {
        if let raw = b.speed, let speed = BreadcrumbPoint.validSpeed(raw) { return speed }
        if let raw = a.speed, let speed = BreadcrumbPoint.validSpeed(raw) { return speed }
        let dt = b.t - a.t
        guard dt > 0 else { return nil }
        let dist = a.geo.distance(to: b.geo)
        guard dist.isFinite, dist >= 0 else { return nil }
        return dist / dt
    }

    static func heatmapStrokes(points: [BreadcrumbPoint]) -> [HeatmapStroke] {
        guard points.count > 1 else { return [] }
        var strokes: [HeatmapStroke] = []
        var current: [GeoPoint] = []
        var currentBucket: SpeedBucket?
        var nextID = 0

        func flush() {
            guard let bucket = currentBucket, current.count >= 2 else {
                current = []
                currentBucket = nil
                return
            }
            strokes.append(HeatmapStroke(id: nextID, points: current, bucket: bucket))
            nextID += 1
            current = []
            currentBucket = nil
        }

        for i in 1..<points.count {
            guard let speed = resolvedSpeed(from: points[i - 1], to: points[i]) else {
                flush()
                continue
            }
            let bucket = SpeedBucket.from(metersPerSecond: speed)
            if bucket == currentBucket {
                current.append(points[i].geo)
            } else {
                flush()
                current = [points[i - 1].geo, points[i].geo]
                currentBucket = bucket
            }
        }
        flush()
        return strokes
    }

    static func stats(points: [BreadcrumbPoint],
                      duration: TimeInterval,
                      distanceMeters: Double) -> DriveTrackStats {
        var top: Double?
        if points.count > 1 {
            for i in 1..<points.count {
                if let speed = resolvedSpeed(from: points[i - 1], to: points[i]) {
                    top = max(top ?? speed, speed)
                }
            }
        }
        let average = (duration > 0 && distanceMeters > 0) ? distanceMeters / duration : nil
        return DriveTrackStats(distanceMeters: distanceMeters,
                               duration: duration,
                               averageSpeedMps: average,
                               topSpeedMps: top)
    }

    static func speedString(metersPerSecond mps: Double?) -> String {
        guard let mps, mps.isFinite, mps >= 0 else { return "–" }
        return String(format: "%.0f mph", SpeedBucket.mph(fromMetersPerSecond: mps))
    }

    static func standing(duration: TimeInterval,
                         ghostEligible: Bool,
                         thisIsBest: Bool,
                         otherBest: TimeInterval?) -> GhostStanding {
        guard ghostEligible else { return .notCounted }
        if thisIsBest {
            if let otherBest { return .newGhost(delta: duration - otherBest) }
            return .firstGhost
        }
        if let otherBest { return .versusGhost(delta: duration - otherBest) }
        return .none
    }

    static func standingTitle(_ standing: GhostStanding) -> String {
        switch standing {
        case .firstGhost, .newGhost: return "New ghost"
        case .versusGhost: return "Vs ghost"
        case .notCounted: return "Not counted"
        case .none: return "Vs ghost"
        }
    }

    static func standingDetail(_ standing: GhostStanding) -> String {
        switch standing {
        case .firstGhost:
            return "This is your ghost."
        case .newGhost(let delta):
            return "\(TimeUtils.signedDeltaString(delta)) \(GhostDeltaStyle.caption(delta))"
        case .versusGhost(let delta):
            return "\(TimeUtils.signedDeltaString(delta)) \(GhostDeltaStyle.caption(delta))"
        case .notCounted:
            return "This run does not count toward your ghost."
        case .none:
            return "—"
        }
    }
}
