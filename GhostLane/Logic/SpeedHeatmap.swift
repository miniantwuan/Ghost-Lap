import Foundation

/// sRGB 0...1. Used for heatmap strokes and the legend so Logic tests can compare colors
/// without SwiftUI.
struct RGBColor: Equatable {
    var r: Double
    var g: Double
    var b: Double

    /// Hue in degrees `[0, 360)`. Near-gray colors report `0`.
    var hueDegrees: Double {
        let maxc = max(r, g, b)
        let minc = min(r, g, b)
        let delta = maxc - minc
        guard delta > 1e-9 else { return 0 }
        let hue: Double
        if maxc == r {
            hue = (g - b) / delta
        } else if maxc == g {
            hue = 2 + (b - r) / delta
        } else {
            hue = 4 + (r - g) / delta
        }
        let degrees = hue * 60
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// Smallest angle between two hues, in degrees `[0, 180]`.
    static func circularHueDelta(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
}

/// This drive's own speed range, from roughly the 5th to the 95th percentile of valid mph.
struct HeatmapScale: Equatable {
    var lowerMph: Double
    var upperMph: Double
    var bucketCount: Int

    static let degenerateSpanMph = 3.0

    var spanMph: Double { upperMph - lowerMph }
    var isDegenerate: Bool { spanMph < Self.degenerateSpanMph }

    /// 0...1 after clamping outside `[lowerMph, upperMph]`. A degenerate range maps everything to 0.5.
    func normalized(_ mph: Double) -> Double {
        guard mph.isFinite else { return 0.5 }
        if isDegenerate { return 0.5 }
        return min(1, max(0, (mph - lowerMph) / spanMph))
    }

    func bucketIndex(_ mph: Double) -> Int {
        let count = max(bucketCount, 1)
        if isDegenerate { return count / 2 }
        let t = normalized(mph)
        return min(count - 1, Int((t * Double(count)).rounded(.down)))
    }

    func color(forMph mph: Double) -> RGBColor {
        SpeedHeatmap.rampColor(normalized: normalized(mph))
    }

    func color(forBucket index: Int) -> RGBColor {
        let count = max(bucketCount, 1)
        if count == 1 || isDegenerate { return SpeedHeatmap.rampColor(normalized: 0.5) }
        let t = Double(min(max(index, 0), count - 1)) / Double(count - 1)
        return SpeedHeatmap.rampColor(normalized: t)
    }
}

/// Labels for the summary legend: real mph at each end, and a middle value when it is distinct.
struct HeatmapLegend: Equatable {
    var lowMph: Double
    var midMph: Double
    var highMph: Double
    var lowLabel: String
    var midLabel: String
    var highLabel: String
    var showsMid: Bool
}

/// Longest-looked-for slow window: the lowest-mean run of a few consecutive segments.
struct SlowestStretch: Equatable {
    var start: GeoPoint
    var end: GeoPoint
    var midpoint: GeoPoint
    var speedMph: Double
}

/// One contiguous stretch of nearly the same continuous color (one `MapPolyline`).
struct HeatmapStroke: Equatable, Identifiable {
    let id: Int
    let points: [GeoPoint]
    /// Kept for tests and callers; no longer a 9-step quantization of the route color.
    let bucket: Int
    let rgb: RGBColor
}

/// Packed result for the summary map: strokes, scale, legend, optional slowest marker.
struct DriveHeatmap: Equatable {
    var strokes: [HeatmapStroke]
    var scale: HeatmapScale
    var legend: HeatmapLegend
    var slowest: SlowestStretch?

    static let empty = DriveHeatmap(
        strokes: [],
        scale: HeatmapScale(lowerMph: 0, upperMph: 0, bucketCount: SpeedHeatmap.defaultBucketCount),
        legend: SpeedHeatmap.legend(for: HeatmapScale(lowerMph: 0, upperMph: 0, bucketCount: SpeedHeatmap.defaultBucketCount)),
        slowest: nil)
}

/// Relative speed heatmap: percentile scale, median then a distance-weighted rolling average,
/// continuous multi-hue ramp, mph legend.
enum SpeedHeatmap {
    static let defaultBucketCount = 9
    static let defaultSmoothWindow = 3
    /// Rolling-average window on top of the median, about a quarter mile.
    static let rollingWindowMiles = 0.25
    static var rollingWindowMeters: Double { rollingWindowMiles * RouteDistance.metersPerMile }
    /// Adjacent segments merge only when their continuous colors are this close (not 9-step buckets).
    static let mergeColorEpsilon = 0.012

    /// Turbo-like red → orange → yellow → green → cyan → blue → violet.
    static let ramp: [RGBColor] = [
        RGBColor(r: 0.90, g: 0.10, b: 0.12),
        RGBColor(r: 0.96, g: 0.48, b: 0.08),
        RGBColor(r: 0.98, g: 0.86, b: 0.12),
        RGBColor(r: 0.28, g: 0.76, b: 0.26),
        RGBColor(r: 0.10, g: 0.80, b: 0.78),
        RGBColor(r: 0.18, g: 0.40, b: 0.94),
        RGBColor(r: 0.42, g: 0.16, b: 0.82),
    ]

    static func mph(fromMetersPerSecond mps: Double) -> Double {
        SpeedBucket.mph(fromMetersPerSecond: mps)
    }

    static func metersPerSecond(fromMph mph: Double) -> Double {
        let factor = SpeedBucket.metersPerSecondToMph
        guard factor != 0 else { return 0 }
        return mph / factor
    }

    static func rampColor(normalized t: Double) -> RGBColor {
        let stops = ramp
        guard stops.count >= 2 else { return stops.first ?? RGBColor(r: 0.5, g: 0.5, b: 0.5) }
        let x = min(1, max(0, t)) * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(x.rounded(.down)))
        let f = x - Double(i)
        let a = stops[i]
        let b = stops[i + 1]
        return RGBColor(r: a.r + (b.r - a.r) * f,
                        g: a.g + (b.g - a.g) * f,
                        b: a.b + (b.b - a.b) * f)
    }

    /// Linear-interpolation percentile. `p` is 0...1. Non-finite values are dropped.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.filter { $0.isFinite }.sorted()
        guard !sorted.isEmpty else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let clamped = min(1, max(0, p))
        let idx = clamped * Double(sorted.count - 1)
        let lo = Int(idx.rounded(.down))
        let hi = min(sorted.count - 1, lo + 1)
        let t = idx - Double(lo)
        return sorted[lo] * (1 - t) + sorted[hi] * t
    }

    static func scale(mphValues: [Double], bucketCount: Int = defaultBucketCount) -> HeatmapScale {
        let valid = mphValues.filter { $0.isFinite && $0 >= 0 }
        let lo = percentile(valid, 0.05) ?? 0
        let hi = percentile(valid, 0.95) ?? lo
        return HeatmapScale(lowerMph: lo, upperMph: max(hi, lo), bucketCount: max(bucketCount, 2))
    }

    static func legend(for scale: HeatmapScale) -> HeatmapLegend {
        let low = scale.lowerMph
        let high = scale.upperMph
        let mid = (low + high) / 2
        let rLow = Int(low.rounded())
        let rHigh = Int(high.rounded())
        let rMid = Int(mid.rounded())
        return HeatmapLegend(
            lowMph: low,
            midMph: mid,
            highMph: high,
            lowLabel: "\(rLow) mph",
            midLabel: "\(rMid)",
            highLabel: "\(rHigh) mph",
            showsMid: rMid != rLow && rMid != rHigh)
    }

    /// Odd-window median (default 3). A single-sample spike disappears; a sustained step stays.
    static func medianSmooth(_ values: [Double], window: Int = defaultSmoothWindow) -> [Double] {
        medianSmoothOptional(values.map { Optional($0) }, window: window).map { $0 ?? 0 }
    }

    /// Same median window; `nil` samples stay `nil` and are ignored by neighbors.
    static func medianSmoothOptional(_ values: [Double?], window: Int = defaultSmoothWindow) -> [Double?] {
        guard window > 0 else { return values }
        let half = window / 2
        return values.enumerated().map { i, value in
            guard value != nil else { return nil }
            let lo = max(0, i - half)
            let hi = min(values.count - 1, i + half)
            let nearby = values[lo...hi].compactMap { $0 }.sorted()
            guard !nearby.isEmpty else { return value }
            return median(nearby)
        }
    }

    static func median(_ sorted: [Double]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let n = sorted.count
        if n % 2 == 1 { return sorted[n / 2] }
        return (sorted[n / 2 - 1] + sorted[n / 2]) / 2
    }

    static func build(points: [BreadcrumbPoint],
                      window: Int = defaultSmoothWindow,
                      bucketCount: Int = defaultBucketCount) -> DriveHeatmap {
        guard points.count > 1 else { return .empty }
        var raw: [Double?] = []
        raw.reserveCapacity(points.count - 1)
        for i in 1..<points.count {
            if let mps = DriveTrack.resolvedSpeed(from: points[i - 1], to: points[i]) {
                raw.append(mph(fromMetersPerSecond: mps))
            } else {
                raw.append(nil)
            }
        }
        let median = medianSmoothOptional(raw, window: window)
        var lengths: [Double] = []
        lengths.reserveCapacity(raw.count)
        for i in 1..<points.count {
            lengths.append(points[i - 1].geo.distance(to: points[i].geo))
        }
        let smoothed = distanceWeightedAverage(values: median, lengths: lengths)
        let scale = scale(mphValues: smoothed.compactMap { $0 }, bucketCount: bucketCount)
        return DriveHeatmap(
            strokes: strokes(points: points, smoothedMph: smoothed, scale: scale),
            scale: scale,
            legend: legend(for: scale),
            slowest: slowestStretch(points: points, smoothedMph: smoothed, window: max(window, 3)))
    }

    /// Distance-weighted linear rolling average. `windowMeters` is the full window (about 0.25 mi);
    /// a sample at the edge of the half-window has weight 0, the sample itself has weight 1.
    /// `nil` samples stay `nil` and are ignored by neighbors.
    static func distanceWeightedAverage(values: [Double?],
                                        lengths: [Double],
                                        windowMeters: Double = rollingWindowMeters) -> [Double?] {
        guard values.count == lengths.count, !values.isEmpty else { return values }
        var mid = [Double](repeating: 0, count: values.count)
        var cursor = 0.0
        for i in 0..<lengths.count {
            let len = max(0, lengths[i])
            mid[i] = cursor + len / 2
            cursor += len
        }
        let half = max(windowMeters, 1) / 2
        return values.enumerated().map { i, value in
            guard value != nil else { return nil }
            var sum = 0.0
            var weight = 0.0
            var j = i
            while j >= 0 {
                let d = mid[i] - mid[j]
                if d > half { break }
                if let v = values[j] {
                    let w = 1.0 - d / half
                    sum += v * w
                    weight += w
                }
                j -= 1
            }
            j = i + 1
            while j < values.count {
                let d = mid[j] - mid[i]
                if d > half { break }
                if let v = values[j] {
                    let w = 1.0 - d / half
                    sum += v * w
                    weight += w
                }
                j += 1
            }
            return weight > 0 ? sum / weight : value
        }
    }

    static func strokes(points: [BreadcrumbPoint],
                        smoothedMph: [Double?],
                        scale: HeatmapScale) -> [HeatmapStroke] {
        guard points.count > 1, smoothedMph.count == points.count - 1 else { return [] }
        var result: [HeatmapStroke] = []
        var current: [GeoPoint] = []
        var currentBucket: Int?
        var currentRGB: RGBColor?
        var nextID = 0

        func flush(bucket: Int?, rgb: RGBColor?) {
            guard current.count >= 2, let rgb else {
                current = []
                currentBucket = nil
                currentRGB = nil
                return
            }
            result.append(HeatmapStroke(id: nextID,
                                        points: current,
                                        bucket: bucket ?? 0,
                                        rgb: rgb))
            nextID += 1
            current = []
            currentBucket = nil
            currentRGB = nil
        }

        for i in 1..<points.count {
            guard let mph = smoothedMph[i - 1] else {
                flush(bucket: currentBucket, rgb: currentRGB)
                continue
            }
            let rgb = scale.color(forMph: mph)
            let bucket = scale.bucketIndex(mph)
            if let currentRGB, colorsNearlyEqual(currentRGB, rgb) {
                current.append(points[i].geo)
            } else {
                flush(bucket: currentBucket, rgb: currentRGB)
                current = [points[i - 1].geo, points[i].geo]
                currentBucket = bucket
                currentRGB = rgb
            }
        }
        flush(bucket: currentBucket, rgb: currentRGB)
        return result
    }

    static func colorsNearlyEqual(_ a: RGBColor, _ b: RGBColor, epsilon: Double = mergeColorEpsilon) -> Bool {
        abs(a.r - b.r) < epsilon && abs(a.g - b.g) < epsilon && abs(a.b - b.b) < epsilon
    }

    /// Lowest-mean run of `window` consecutive valid segments (a sustained stretch, not one sample).
    static func slowestStretch(points: [BreadcrumbPoint],
                               smoothedMph: [Double?],
                               window: Int = 3) -> SlowestStretch? {
        guard window >= 2,
              points.count >= window + 1,
              smoothedMph.count == points.count - 1 else { return nil }
        let lastStart = smoothedMph.count - window
        guard lastStart >= 0 else { return nil }
        var bestStart: Int?
        var bestScore = Double.infinity
        if lastStart >= 0 {
            for start in 0...lastStart {
                let slice = smoothedMph[start..<(start + window)]
                let vals = slice.compactMap { $0 }
                guard vals.count == window else { continue }
                let score = vals.reduce(0, +) / Double(vals.count)
                if score < bestScore {
                    bestScore = score
                    bestStart = start
                }
            }
        }
        guard let start = bestStart, bestScore.isFinite else { return nil }
        return SlowestStretch(start: points[start].geo,
                              end: points[start + window].geo,
                              midpoint: points[start + window / 2].geo,
                              speedMph: bestScore)
    }
}
