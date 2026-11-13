import Foundation

/// Per-stretch numbers for the after-drive summary: time, distance, average,
/// top speed, ghost delta, and the speed scale the highlight and legend share.
/// Pure Foundation. Data is never deleted; this is a display calculation.
struct StretchStats: Equatable {
    var duration: TimeInterval
    var distanceMeters: Double
    var averageSpeedMps: Double?
    var topSpeedMps: Double?
    /// `duration - ghostSeconds`. Nil when there is no ghost over this range.
    var ghostDelta: TimeInterval?
    var scale: HeatmapScale
    var legend: HeatmapLegend
}

enum StretchSummary {
    /// Stats for the path between `startMeters` and `endMeters` along `points`.
    ///
    /// `ghostSeconds` is the ghost's time over the same distance (from
    /// `StretchComparison.ghostSeconds`); pass `nil` when there is no ghost.
    /// `mphValues` are the speeds already used to color this stretch's highlight
    /// (the heatmap vertices), so the legend is built from the same samples and
    /// the same 5th–95th percentile scale as the recolored highlight.
    static func stats(points: [BreadcrumbPoint],
                      startMeters: Double,
                      endMeters: Double,
                      ghostSeconds: TimeInterval?,
                      mphValues: [Double] = []) -> StretchStats {
        let lo = min(startMeters, endMeters)
        let hi = max(startMeters, endMeters)
        let distance = max(0, hi - lo)
        let profile = TrackDistanceProfile.build(points)
        let duration: TimeInterval
        if let profile {
            let elapsed = profile.elapsed(atDistance: hi) - profile.elapsed(atDistance: lo)
            duration = elapsed.isFinite ? max(0, elapsed) : 0
        } else {
            duration = 0
        }
        let sliced = slice(points, from: lo, to: hi)
        var top: Double?
        if sliced.count > 1 {
            for i in 1..<sliced.count {
                if let speed = DriveTrack.resolvedSpeed(from: sliced[i - 1], to: sliced[i]) {
                    top = max(top ?? speed, speed)
                }
            }
        }
        let average = (duration > 0 && distance > 0) ? distance / duration : nil
        let ghostDelta: TimeInterval? = ghostSeconds.map { duration - $0 }
        let mph = mphValues.filter { $0.isFinite && $0 >= 0 }
        let source = mph.isEmpty ? mphFromSlice(sliced) : mph
        let scale = SpeedHeatmap.scale(mphValues: source)
        return StretchStats(duration: duration,
                            distanceMeters: distance,
                            averageSpeedMps: average,
                            topSpeedMps: top,
                            ghostDelta: ghostDelta,
                            scale: scale,
                            legend: SpeedHeatmap.legend(for: scale))
    }

    /// Recolor vertices with `scale` so painted colors match `SpeedHeatmap.legend(for: scale)`.
    static func recolored(_ vertices: [HeatmapVertex], scale: HeatmapScale) -> [HeatmapVertex] {
        vertices.map { vertex in
            var next = vertex
            next.rgb = scale.color(forMph: vertex.mph)
            return next
        }
    }

    /// Breadcrumbs covering `[startMeters, endMeters]`, with interpolated ends
    /// so a stretch at the start or end of the path has accurate times.
    static func slice(_ points: [BreadcrumbPoint],
                      from startMeters: Double,
                      to endMeters: Double) -> [BreadcrumbPoint] {
        guard let profile = TrackDistanceProfile.build(points) else { return [] }
        let lo = min(max(min(startMeters, endMeters), 0), profile.length)
        let hi = min(max(max(startMeters, endMeters), 0), profile.length)
        var result: [BreadcrumbPoint] = []
        if let first = interpolated(in: profile, at: lo) {
            result.append(first)
        }
        for i in 0..<profile.distances.count {
            if profile.distances[i] > lo + 0.5 && profile.distances[i] < hi - 0.5 {
                result.append(profile.points[i])
            }
        }
        if let last = interpolated(in: profile, at: hi) {
            if let prev = result.last, abs(prev.t - last.t) < 1e-9,
               prev.geo.distance(to: last.geo) < 0.5 {
                result[result.count - 1] = last
            } else {
                result.append(last)
            }
        }
        return result
    }

    private static func interpolated(in profile: TrackDistanceProfile,
                                     at target: Double) -> BreadcrumbPoint? {
        guard !profile.points.isEmpty else { return nil }
        let (lo, hi, u) = profile.segment(at: target)
        let a = profile.points[lo]
        let b = profile.points[hi]
        let lat = a.lat + u * (b.lat - a.lat)
        let lon = a.lon + u * (b.lon - a.lon)
        let t = a.t + u * (b.t - a.t)
        let speed: Double?
        if let sa = BreadcrumbPoint.validSpeed(a.speed ?? .nan),
           let sb = BreadcrumbPoint.validSpeed(b.speed ?? .nan) {
            speed = sa + u * (sb - sa)
        } else {
            speed = BreadcrumbPoint.validSpeed(a.speed ?? .nan)
                ?? BreadcrumbPoint.validSpeed(b.speed ?? .nan)
        }
        return BreadcrumbPoint(lat: lat, lon: lon, t: t, speed: speed)
    }

    private static func mphFromSlice(_ points: [BreadcrumbPoint]) -> [Double] {
        guard points.count > 1 else { return [] }
        var values: [Double] = []
        for i in 1..<points.count {
            if let speed = DriveTrack.resolvedSpeed(from: points[i - 1], to: points[i]) {
                values.append(SpeedHeatmap.mph(fromMetersPerSecond: speed))
            }
        }
        return values
    }
}
