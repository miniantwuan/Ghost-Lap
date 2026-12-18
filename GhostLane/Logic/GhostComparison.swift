import Foundation

/// Cumulative distance along a GPS track, used to interpolate elapsed time at a distance mark.
/// Stationary samples are dropped so jitter does not invent extra length; dwell time stays in the
/// next moving step.
struct TrackDistanceProfile: Equatable {
    var distances: [Double]
    var times: [Double]
    var points: [BreadcrumbPoint]
    var length: Double

    static func build(_ raw: [BreadcrumbPoint]) -> TrackDistanceProfile? {
        guard let first = raw.first else { return nil }
        var distances = [0.0]
        var times = [first.t]
        var kept = [first]
        var total = 0.0
        var last = first
        var lastT = first.t
        for point in raw.dropFirst() {
            let step = last.geo.distance(to: point.geo)
            guard step.isFinite, step > 0 else { continue }
            total += step
            let t = point.t.isFinite ? max(point.t, lastT) : lastT
            distances.append(total)
            times.append(t)
            kept.append(point)
            last = point
            lastT = t
        }
        guard total > 0, kept.count >= 2 else { return nil }
        return TrackDistanceProfile(distances: distances, times: times, points: kept, length: total)
    }

    /// Elapsed seconds from the start of the track at `target` meters along it.
    func elapsed(atDistance target: Double) -> Double {
        let (lo, hi, u) = segment(at: target)
        return times[lo] + u * (times[hi] - times[lo])
    }

    /// Meters along the track of the point nearest `position`, looking only at the stretch from `lower` to `upper`
    /// meters (so a loop or an out-and-back cannot match the wrong pass). Nil when the nearest point of that stretch
    /// is more than `maxOffRoute` meters away (a different road, or a GPS jump).
    func nearestMark(to position: GeoPoint, from lower: Double, to upper: Double, maxOffRoute: Double) -> Double? {
        guard distances.count >= 2, upper >= lower else { return nil }
        var best: (mark: Double, distance: Double)?
        for i in 0..<(distances.count - 1) {
            if distances[i + 1] < lower { continue }
            if distances[i] > upper { break }
            let hit = GeoPoint.closestPoint(onSegmentFrom: points[i].geo, to: points[i + 1].geo, target: position)
            let mark = distances[i] + hit.fraction * (distances[i + 1] - distances[i])
            guard mark >= lower - 1e-9, mark <= upper + 1e-9 else { continue }
            if best == nil || hit.distance < best!.distance {
                best = (mark, hit.distance)
            }
        }
        guard let best, best.distance <= maxOffRoute else { return nil }
        return best.mark
    }

    /// Points that draw this distance range on the map, including interpolated ends so a
    /// highlighted stretch matches the chip even when GPS samples sit elsewhere.
    func mapPoints(from start: Double, to end: Double) -> [GeoPoint] {
        let loD = min(start, end)
        let hiD = max(start, end)
        var result: [GeoPoint] = []
        if let first = interpolatedPoint(at: loD) {
            result.append(first)
        }
        for i in 0..<distances.count {
            if distances[i] > loD && distances[i] < hiD {
                result.append(points[i].geo)
            }
        }
        if let last = interpolatedPoint(at: hiD) {
            if result.last != last { result.append(last) }
        }
        return result
    }

    private func interpolatedPoint(at target: Double) -> GeoPoint? {
        guard !points.isEmpty else { return nil }
        let (lo, hi, u) = segment(at: target)
        let a = points[lo].geo
        let b = points[hi].geo
        return GeoPoint(latitude: a.latitude + u * (b.latitude - a.latitude),
                        longitude: a.longitude + u * (b.longitude - a.longitude))
    }

    /// Indices of the segment containing `target`, and the fraction along it (`0...1`).
    func segment(at target: Double) -> (lo: Int, hi: Int, u: Double) {
        let last = distances.count - 1
        let d = min(max(target, 0), length)
        if d <= distances[0] { return (0, min(1, last), 0) }
        if d >= length { return (max(0, last - 1), last, 1) }
        var lo = 0
        var hi = last
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if distances[mid] <= d { lo = mid } else { hi = mid }
        }
        let span = distances[hi] - distances[lo]
        let u = span > 0 ? (d - distances[lo]) / span : 0
        return (lo, hi, u)
    }

    /// Distance range → track indices, coordinates (interpolated ends), and a bounding box.
    /// Used by stretch-chip zoom and by logic tests that cannot import MapKit.
    func span(from startMeters: Double, to endMeters: Double) -> TrackSpan {
        let loD = min(startMeters, endMeters)
        let hiD = max(startMeters, endMeters)
        let (loS, _, _) = segment(at: loD)
        let (_, hiE, _) = segment(at: hiD)
        let points = mapPoints(from: loD, to: hiD)
        return TrackSpan(startMeters: loD,
                         endMeters: hiD,
                         startIndex: loS,
                         endIndex: hiE,
                         points: points,
                         bounds: GeoBounds.fitting(points))
    }
}

/// A chip's slice of a track: distance range, enclosing sample indices, path, bounds.
struct TrackSpan: Equatable {
    var startMeters: Double
    var endMeters: Double
    var startIndex: Int
    var endIndex: Int
    var points: [GeoPoint]
    var bounds: GeoBounds?

    /// Bounds padded for a map camera, or nil when there are no points.
    func cameraBounds(paddingFraction: Double = 0.18, minSpanMeters: Double = 500) -> GeoBounds? {
        bounds?.padded(fraction: paddingFraction, minSpanMeters: minSpanMeters)
    }
}

/// One equal-distance slice of a drive versus the ghost.
struct StretchComparison: Equatable, Identifiable {
    var index: Int
    var startMeters: Double
    var endMeters: Double
    var driveSeconds: TimeInterval
    var ghostSeconds: TimeInterval
    var delta: TimeInterval
    var mapPoints: [GeoPoint]

    var id: Int { index }

    /// Delta shown on a chip: below the even threshold this is `0` so the label matches “even”.
    var displayDelta: TimeInterval {
        GhostDeltaStyle.state(delta) == .even ? 0 : delta
    }
}

/// Distance-aligned stretch comparison of a saved drive against the route's ghost.
struct GhostComparison: Equatable {
    var stretches: [StretchComparison]
    var unavailable: Unavailable?

    enum Unavailable: Equatable {
        /// This drive has no usable path (no points, or they never moved).
        case missingTrack
        /// There is no other ghost path to compare against.
        case noGhostTrack
        /// Both paths exist but the shared length is too short for a stable split.
        case tooShort
    }

    /// Shared length below this is treated as too short for 4 stretches (GPS noise would dominate).
    static let minRouteMeters: Double = 800
    /// Aim for about this many meters per chip, then clamp to 4...8.
    static let metersPerStretchHint: Double = 800
    static let minStretchCount = 4
    static let maxStretchCount = 8

    static let empty = GhostComparison(stretches: [], unavailable: .missingTrack)

    var isReady: Bool { unavailable == nil && !stretches.isEmpty }

    /// The stretch that lost the most time (largest positive delta above the even threshold).
    var worstLosingIndex: Int? {
        stretches.enumerated()
            .filter { GhostDeltaStyle.state($0.element.delta) == .behind }
            .max(by: { $0.element.delta < $1.element.delta })?
            .offset
    }

    var worstLosingStretch: StretchComparison? {
        guard let worstLosingIndex else { return nil }
        return stretches[worstLosingIndex]
    }

    static func stretchCount(forMeters length: Double) -> Int {
        let hinted = Int((length / metersPerStretchHint).rounded())
        return min(maxStretchCount, max(minStretchCount, hinted))
    }

    /// Compare `drive` to `ghost` by meters along each track, up to the shorter length.
    /// Extra GPS length on the longer run is ignored so a 2–5% wiggly path does not smear
    /// a fake “behind” onto every chip. Equal-distance slices, 4 to 8 of them.
    static func compare(drive drivePoints: [BreadcrumbPoint],
                        ghost ghostPoints: [BreadcrumbPoint]) -> GhostComparison {
        guard let drive = TrackDistanceProfile.build(drivePoints) else {
            return GhostComparison(stretches: [], unavailable: .missingTrack)
        }
        guard let ghost = TrackDistanceProfile.build(ghostPoints) else {
            return GhostComparison(stretches: [], unavailable: .noGhostTrack)
        }
        let shared = min(drive.length, ghost.length)
        guard shared >= minRouteMeters else {
            return GhostComparison(stretches: [], unavailable: .tooShort)
        }
        let count = stretchCount(forMeters: shared)
        var stretches: [StretchComparison] = []
        stretches.reserveCapacity(count)
        for k in 0..<count {
            let start = shared * Double(k) / Double(count)
            let end = shared * Double(k + 1) / Double(count)
            let driveSeconds = drive.elapsed(atDistance: end) - drive.elapsed(atDistance: start)
            let ghostSeconds = ghost.elapsed(atDistance: end) - ghost.elapsed(atDistance: start)
            guard driveSeconds.isFinite, ghostSeconds.isFinite else { continue }
            stretches.append(StretchComparison(
                index: k,
                startMeters: start,
                endMeters: end,
                driveSeconds: driveSeconds,
                ghostSeconds: ghostSeconds,
                delta: driveSeconds - ghostSeconds,
                mapPoints: drive.mapPoints(from: start, to: end)
            ))
        }
        if stretches.isEmpty {
            return GhostComparison(stretches: [], unavailable: .tooShort)
        }
        return GhostComparison(stretches: stretches, unavailable: nil)
    }
}
