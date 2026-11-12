import Foundation

/// sRGB 0...1. Used for heatmap strokes, vertices, and the legend so Logic tests can compare
/// colors without SwiftUI.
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

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// 0xRRGGBB, components in 0...1.
    init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    var hex: UInt32 {
        let r = UInt32((min(1, max(0, self.r)) * 255).rounded())
        let g = UInt32((min(1, max(0, self.g)) * 255).rounded())
        let b = UInt32((min(1, max(0, self.b)) * 255).rounded())
        return (r << 16) | (g << 8) | b
    }

    /// Euclidean distance in OKLab (about 0.1 is a clearly visible step).
    func perceptualDistance(to other: RGBColor) -> Double {
        let a = okLab
        let b = other.okLab
        let dL = a.L - b.L
        let da = a.a - b.a
        let db = a.b - b.b
        return (dL * dL + da * da + db * db).squareRoot()
    }

    var okLab: OKLab {
        let lr = RGBColor.linearize(r)
        let lg = RGBColor.linearize(g)
        let lb = RGBColor.linearize(b)
        let l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
        let m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
        let s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb
        let l_ = cbrt(l)
        let m_ = cbrt(m)
        let s_ = cbrt(s)
        return OKLab(
            L: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            a: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            b: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_)
    }

    static func from(okLab lab: OKLab) -> RGBColor {
        let l_ = lab.L + 0.3963377774 * lab.a + 0.2158037573 * lab.b
        let m_ = lab.L - 0.1055613458 * lab.a - 0.0638541728 * lab.b
        let s_ = lab.L - 0.0897333639 * lab.a - 1.2914855480 * lab.b
        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_
        let lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return RGBColor(r: delinearize(lr), g: delinearize(lg), b: delinearize(lb))
    }

    /// Interpolate in OKLab so midpoints stay perceptually even (sRGB lerp muddies yellow↔green).
    static func lerpOKLab(_ a: RGBColor, _ b: RGBColor, t: Double) -> RGBColor {
        let x = min(1, max(0, t))
        return from(okLab: a.okLab.lerp(to: b.okLab, t: x))
    }

    private static func linearize(_ c: Double) -> Double {
        let x = min(1, max(0, c))
        return x <= 0.0404482362771082 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }

    private static func delinearize(_ c: Double) -> Double {
        let x = min(1, max(0, c))
        if x <= 0.0031308 { return 12.92 * x }
        return min(1, max(0, 1.055 * pow(x, 1.0 / 2.4) - 0.055))
    }
}

/// OKLab coordinates (Björn Ottosson). `L` is perceptual lightness.
struct OKLab: Equatable {
    var L: Double
    var a: Double
    var b: Double

    func lerp(to other: OKLab, t: Double) -> OKLab {
        OKLab(L: L + (other.L - L) * t,
              a: a + (other.a - a) * t,
              b: b + (other.b - b) * t)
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

/// One short piece of the route, used by tests. The summary map draws a true gradient
/// from `HeatmapVertex` runs instead of these constant-color strokes.
struct HeatmapStroke: Equatable, Identifiable {
    let id: Int
    let points: [GeoPoint]
    /// Kept for tests and callers; no longer a 9-step quantization of the route color.
    let bucket: Int
    let rgb: RGBColor
}

/// One sample along the heat-map path, with a continuous color after smoothing.
struct HeatmapVertex: Equatable {
    var point: GeoPoint
    var mph: Double
    var rgb: RGBColor
    /// Fraction along *this run*, 0 at the run's start and 1 at its end (gradient renderer).
    var location: Double
    /// Cumulative path distance from the drive's first point, in meters.
    var distanceMeters: Double
}

/// A contiguous run of vertices (a GPS hole with no valid speed starts a new run).
struct HeatmapRun: Equatable {
    var vertices: [HeatmapVertex]
}

/// Packed result for the summary map: gradient runs, scale, legend, optional slowest marker.
struct DriveHeatmap: Equatable {
    var runs: [HeatmapRun]
    var strokes: [HeatmapStroke]
    var scale: HeatmapScale
    var legend: HeatmapLegend
    var slowest: SlowestStretch?

    static let empty = DriveHeatmap(
        runs: [],
        strokes: [],
        scale: HeatmapScale(lowerMph: 0, upperMph: 0, bucketCount: SpeedHeatmap.defaultBucketCount),
        legend: SpeedHeatmap.legend(for: HeatmapScale(lowerMph: 0, upperMph: 0, bucketCount: SpeedHeatmap.defaultBucketCount)),
        slowest: nil)

    var vertices: [HeatmapVertex] { runs.flatMap(\.vertices) }

    var hasPath: Bool { runs.contains { $0.vertices.count >= 2 } }

    /// Vertices covering `[startMeters, endMeters]`, with interpolated ends so a chip highlight
    /// matches the stretch even when samples sit elsewhere.
    func vertices(from startMeters: Double, to endMeters: Double) -> [HeatmapVertex] {
        let lo = min(startMeters, endMeters)
        let hi = max(startMeters, endMeters)
        var result: [HeatmapVertex] = []
        for run in runs {
            let verts = run.vertices
            guard verts.count >= 2 else { continue }
            let runLo = verts.first!.distanceMeters
            let runHi = verts.last!.distanceMeters
            if runHi < lo || runLo > hi { continue }
            if let start = interpolatedVertex(in: verts, at: max(lo, runLo)) {
                appendDistinct(&result, start)
            }
            for v in verts {
                if v.distanceMeters > lo + 0.5 && v.distanceMeters < hi - 0.5 {
                    appendDistinct(&result, v)
                }
            }
            if let end = interpolatedVertex(in: verts, at: min(hi, runHi)) {
                appendDistinct(&result, end)
            }
        }
        return result
    }

    private func appendDistinct(_ result: inout [HeatmapVertex], _ vertex: HeatmapVertex) {
        if let last = result.last, abs(last.distanceMeters - vertex.distanceMeters) < 0.5 {
            result[result.count - 1] = vertex
        } else {
            result.append(vertex)
        }
    }

    private func interpolatedVertex(in verts: [HeatmapVertex], at distance: Double) -> HeatmapVertex? {
        guard let first = verts.first, let last = verts.last else { return nil }
        if distance <= first.distanceMeters { return first }
        if distance >= last.distanceMeters { return last }
        for i in 0..<(verts.count - 1) {
            let a = verts[i]
            let b = verts[i + 1]
            let lo = min(a.distanceMeters, b.distanceMeters)
            let hi = max(a.distanceMeters, b.distanceMeters)
            if distance < lo || distance > hi { continue }
            let span = hi - lo
            let t = span > 1e-9 ? (distance - lo) / span : 0
            return HeatmapVertex(
                point: GeoPoint(latitude: a.point.latitude + (b.point.latitude - a.point.latitude) * t,
                                longitude: a.point.longitude + (b.point.longitude - a.point.longitude) * t),
                mph: a.mph + (b.mph - a.mph) * t,
                rgb: RGBColor.lerpOKLab(a.rgb, b.rgb, t: t),
                location: a.location + (b.location - a.location) * t,
                distanceMeters: distance)
        }
        return nil
    }
}

/// Colors and unit-distance locations for one continuous gradient polyline.
struct HeatmapGradientStops: Equatable {
    var points: [GeoPoint]
    var colors: [RGBColor]
    var mph: [Double]
    var locations: [Double]
    var distanceMeters: [Double]

    static let empty = HeatmapGradientStops(points: [], colors: [], mph: [],
                                            locations: [], distanceMeters: [])

    var isUsable: Bool { points.count >= 2 && points.count == colors.count && colors.count == locations.count }
}

/// Relative speed heatmap: percentile scale, median then a short distance-weighted rolling
/// average (for the tortoise / slowest stretch), plus a longer Gaussian on speed used
/// only for color, perceptually even sequential ramp, mph legend, per-point vertices.
enum SpeedHeatmap {
    static let defaultBucketCount = 9
    static let defaultSmoothWindow = 3
    /// Rolling-average window on top of the median, used for the slowest-stretch marker.
    /// A quarter mile flattened highway variation into long plateaus; about 100 m still
    /// damps GPS jitter. Color uses `colorSmoothSigmaMeters` instead.
    static let rollingWindowMeters = 100.0
    /// Color-only Gaussian σ, in meters, applied after the 3-point median. A 3σ radius
    /// is about 420 m (the 300–400 m window). Symmetric, so there is no lag. In 120…150
    /// so a slowdown longer than about 0.2 mi (~320 m) stays clearly visible.
    static let colorSmoothSigmaMeters = 140.0
    /// Former window, kept so tests can compare the two.
    static let legacyRollingWindowMiles = 0.25
    static var legacyRollingWindowMeters: Double { legacyRollingWindowMiles * RouteDistance.metersPerMile }
    /// Adjacent samples closer than this are collapsed (crawling GPS chatter).
    static let minVertexSpacingMeters = 12.0
    /// Long GPS steps get intermediate vertices so the gradient can blend, about 50–100 m.
    static let maxVertexSpacingMeters = 80.0
    /// Adjacent segments merge only when their continuous colors are this close (tests).
    static let mergeColorEpsilon = 0.012

    /// Slowest stop as 0xRRGGBB. Deep red-orange, visibly more orange than the
    /// police reds (`Theme.warning` #FF5C73, `Theme.reportFill` #B82433). Change
    /// this one value to `0xE02020` (or similar) if Anthony ever wants true red.
    static let slowestStopHex: UInt32 = 0xE8501E

    /// Classic high-contrast speed ramp, slow → fast, 0xRRGGBB.
    /// Mid (t = 0.5) is green. Blue is only the fast end; no indigo.
    /// Interpolated in OKLab by `rampColor(normalized:)`.
    static let rampHexes: [UInt32] = [
        slowestStopHex, // #E8501E deep red-orange (slow)
        0xF18C14,       // orange
        0xF5D220,       // yellow
        0x3DCC3A,       // green (mid)
        0x1ACFCF,       // cyan
        0x2B6FFF,       // blue (fast)
    ]

    static var ramp: [RGBColor] { rampHexes.map { RGBColor(hex: $0) } }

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
        // Return the stop itself at the ends so the legend and tests match the palette source exactly.
        if f <= 1e-12 { return stops[i] }
        if f >= 1 - 1e-12 { return stops[i + 1] }
        return RGBColor.lerpOKLab(stops[i], stops[i + 1], t: f)
    }

    /// Dense samples of `rampColor` for a SwiftUI `LinearGradient`, so the legend uses the
    /// same OKLab interpolation as the map (a 6-stop sRGB gradient would look jumpy).
    static func legendSwatchColors(count: Int = 24) -> [RGBColor] {
        let n = max(count, 2)
        return (0..<n).map { rampColor(normalized: Double($0) / Double(n - 1)) }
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
        // 100 m series: slowest-stretch marker and any leftover stats. Timing / ghost
        // / stretch chips do not use these speeds (they have their own path).
        let smoothed = distanceWeightedAverage(values: median, lengths: lengths)
        // Color only: Gaussian after the median. Percentiles come from this series
        // so the ramp still spans what is actually painted (a 0.25 mi dip is slightly
        // shallower after 300–400 m smoothing; p5/p95 on the unsmoothed-for-color
        // values would leave it short of the warm end).
        let colorMph = gaussianSmooth(values: median, lengths: lengths)
        let scale = scale(mphValues: colorMph.compactMap { $0 }, bucketCount: bucketCount)
        let runs = vertexRuns(points: points, lengths: lengths, smoothedMph: colorMph, scale: scale)
        return DriveHeatmap(
            runs: runs,
            strokes: strokes(from: runs, scale: scale),
            scale: scale,
            legend: legend(for: scale),
            slowest: slowestStretch(points: points, smoothedMph: smoothed, window: max(window, 3)))
    }

    /// Distance-weighted linear rolling average. `windowMeters` is the full window (default
    /// about 100 m); a sample at the edge of the half-window has weight 0, the sample itself
    /// has weight 1. `nil` samples stay `nil` and are ignored by neighbors.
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

    /// Distance-based Gaussian on speeds, for color only. Symmetric (forward and
    /// backward), so a slowdown's minimum stays at its true center. `nil` samples
    /// stay `nil` and are ignored by neighbors. Neighbors farther than 3σ are skipped.
    static func gaussianSmooth(values: [Double?],
                               lengths: [Double],
                               sigmaMeters: Double = colorSmoothSigmaMeters) -> [Double?] {
        guard values.count == lengths.count, !values.isEmpty else { return values }
        let sigma = max(sigmaMeters, 1)
        let radius = 3 * sigma
        var mid = [Double](repeating: 0, count: values.count)
        var cursor = 0.0
        for i in 0..<lengths.count {
            let len = max(0, lengths[i])
            mid[i] = cursor + len / 2
            cursor += len
        }
        let invTwoSigma2 = 1.0 / (2.0 * sigma * sigma)
        return values.enumerated().map { i, value in
            guard value != nil else { return nil }
            var sum = 0.0
            var weight = 0.0
            var j = i
            while j >= 0 {
                let d = mid[i] - mid[j]
                if d > radius { break }
                if let v = values[j] {
                    let w = exp(-d * d * invTwoSigma2)
                    sum += v * w
                    weight += w
                }
                j -= 1
            }
            j = i + 1
            while j < values.count {
                let d = mid[j] - mid[i]
                if d > radius { break }
                if let v = values[j] {
                    let w = exp(-d * d * invTwoSigma2)
                    sum += v * w
                    weight += w
                }
                j += 1
            }
            return weight > 0 ? sum / weight : value
        }
    }

    /// Build contiguous vertex runs, sampling about every 50–100 m (or every GPS point
    /// when the spacing is already in that range). A nil-speed hole starts a new run.
    static func vertexRuns(points: [BreadcrumbPoint],
                           lengths: [Double],
                           smoothedMph: [Double?],
                           scale: HeatmapScale) -> [HeatmapRun] {
        guard points.count > 1,
              lengths.count == points.count - 1,
              smoothedMph.count == points.count - 1 else { return [] }
        var runs: [HeatmapRun] = []
        var current: [HeatmapVertex] = []

        func flush() {
            guard current.count >= 2 else {
                current = []
                return
            }
            runs.append(HeatmapRun(vertices: renormalizeLocations(current)))
            current = []
        }

        func emit(point: GeoPoint, distance: Double, mph: Double, force: Bool) {
            if !force, let last = current.last, distance - last.distanceMeters < minVertexSpacingMeters {
                return
            }
            if force, let last = current.last, distance - last.distanceMeters < 3 {
                current[current.count - 1] = HeatmapVertex(
                    point: point,
                    mph: mph,
                    rgb: scale.color(forMph: mph),
                    location: 0,
                    distanceMeters: distance)
                return
            }
            current.append(HeatmapVertex(
                point: point,
                mph: mph,
                rgb: scale.color(forMph: mph),
                location: 0,
                distanceMeters: distance))
        }

        var cum = 0.0
        for i in 0..<smoothedMph.count {
            let len = max(0, lengths[i])
            guard let mph = smoothedMph[i], mph.isFinite else {
                if let last = current.last {
                    emit(point: points[i].geo, distance: cum, mph: last.mph, force: true)
                }
                flush()
                cum += len
                continue
            }
            if current.isEmpty {
                emit(point: points[i].geo, distance: cum, mph: mph, force: true)
            }
            if len > maxVertexSpacingMeters {
                var d = cum + maxVertexSpacingMeters
                let end = cum + len
                while d < end - minVertexSpacingMeters {
                    let t = (d - cum) / len
                    let point = interpolate(points[i].geo, points[i + 1].geo, t: t)
                    emit(point: point, distance: d, mph: mph, force: false)
                    d += maxVertexSpacingMeters
                }
            }
            let endMph: Double
            if i + 1 < smoothedMph.count, let next = smoothedMph[i + 1], next.isFinite {
                endMph = (mph + next) / 2
            } else {
                endMph = mph
            }
            emit(point: points[i + 1].geo, distance: cum + len, mph: endMph, force: true)
            cum += len
        }
        flush()
        return runs
    }

    static func renormalizeLocations(_ verts: [HeatmapVertex]) -> [HeatmapVertex] {
        guard let first = verts.first, let last = verts.last else { return verts }
        let span = last.distanceMeters - first.distanceMeters
        if span <= 1e-9 {
            return verts.enumerated().map { i, v in
                var x = v
                x.location = verts.count == 1 ? 0 : Double(i) / Double(verts.count - 1)
                return x
            }
        }
        return verts.map { v in
            var x = v
            x.location = (v.distanceMeters - first.distanceMeters) / span
            return x
        }
    }

    static func interpolate(_ a: GeoPoint, _ b: GeoPoint, t: Double) -> GeoPoint {
        GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * t,
                 longitude: a.longitude + (b.longitude - a.longitude) * t)
    }

    /// Colors and 0...1 locations for one gradient polyline, from *this* vertex
    /// list's own cumulative distance. A chip highlight must not reuse the parent
    /// run's locations (that compressed the gradient into the first fraction of
    /// the stretch and left the rest a flat band of the last color).
    /// Intermediate vertices closer than this to the last kept point are dropped
    /// (points, colors, and mph together) so the renderer never sees a zero-length
    /// step. First and last vertices are always kept.
    static let minGradientStepMeters = 5.0

    static func gradientStops(for vertices: [HeatmapVertex]) -> HeatmapGradientStops {
        guard vertices.count >= 2 else { return .empty }
        var kept: [HeatmapVertex] = [vertices[0]]
        let lastIndex = vertices.count - 1
        for i in 1..<lastIndex {
            let previous = kept[kept.count - 1]
            if previous.point.distance(to: vertices[i].point) >= minGradientStepMeters {
                kept.append(vertices[i])
            }
        }
        let last = vertices[lastIndex]
        if kept.count >= 2,
           kept[kept.count - 1].point.distance(to: last.point) < minGradientStepMeters {
            // Keep the true endpoint; replace the last intermediate so we do not
            // add a near-zero step.
            kept[kept.count - 1] = last
        } else {
            kept.append(last)
        }
        var points: [GeoPoint] = []
        var colors: [RGBColor] = []
        var mph: [Double] = []
        var dist: [Double] = []
        points.reserveCapacity(kept.count)
        colors.reserveCapacity(kept.count)
        mph.reserveCapacity(kept.count)
        dist.reserveCapacity(kept.count)
        for vertex in kept {
            let d = points.isEmpty ? 0.0 : (dist[dist.count - 1] + points[points.count - 1].distance(to: vertex.point))
            points.append(vertex.point)
            colors.append(vertex.rgb)
            mph.append(vertex.mph)
            dist.append(d)
        }
        guard points.count >= 2 else { return .empty }
        let total = dist.last ?? 0
        let raw: [Double]
        if total <= 1e-9 {
            let lastN = Double(points.count - 1)
            raw = points.indices.map { lastN > 0 ? Double($0) / lastN : 0 }
        } else {
            raw = dist.map { $0 / total }
        }
        return HeatmapGradientStops(points: points,
                                    colors: colors,
                                    mph: mph,
                                    locations: sanitizeLocations(raw),
                                    distanceMeters: dist)
    }

    /// First is 0, last is 1, strictly increasing, every value in 0...1.
    static func sanitizeLocations(_ raw: [Double]) -> [Double] {
        guard raw.count >= 2 else { return raw.map { min(1, max(0, $0)) } }
        var out = raw.map { min(1, max(0, $0)) }
        out[0] = 0
        out[out.count - 1] = 1
        let minStep = 1.0 / Double(max(10_000, out.count * 4))
        for i in 1..<out.count where out[i] <= out[i - 1] {
            out[i] = min(1, out[i - 1] + minStep)
        }
        out[out.count - 1] = 1
        if out[out.count - 2] >= 1 - minStep / 2 {
            let peak = max(out[out.count - 2], minStep)
            let target = 1 - minStep
            for i in 1..<(out.count - 1) {
                out[i] = (out[i] / peak) * target
            }
            out[0] = 0
            for i in 1..<out.count where out[i] <= out[i - 1] {
                out[i] = min(1, out[i - 1] + minStep)
            }
            out[out.count - 1] = 1
        }
        return out
    }

    /// One short stroke per adjacent vertex pair, for tests and any leftover callers.
    static func strokes(from runs: [HeatmapRun], scale: HeatmapScale) -> [HeatmapStroke] {
        var result: [HeatmapStroke] = []
        var nextID = 0
        for run in runs {
            let verts = run.vertices
            guard verts.count >= 2 else { continue }
            for i in 0..<(verts.count - 1) {
                result.append(HeatmapStroke(id: nextID,
                                            points: [verts[i].point, verts[i + 1].point],
                                            bucket: scale.bucketIndex(verts[i].mph),
                                            rgb: verts[i].rgb))
                nextID += 1
            }
        }
        return result
    }

    static func strokes(points: [BreadcrumbPoint],
                        smoothedMph: [Double?],
                        scale: HeatmapScale) -> [HeatmapStroke] {
        var lengths: [Double] = []
        lengths.reserveCapacity(max(0, points.count - 1))
        if points.count > 1 {
            for i in 1..<points.count {
                lengths.append(points[i - 1].geo.distance(to: points[i].geo))
            }
        }
        let runs = vertexRuns(points: points, lengths: lengths, smoothedMph: smoothedMph, scale: scale)
        return strokes(from: runs, scale: scale)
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
