import Foundation

/// A point in view/screen space, in the same units the map projection uses (points, not pixels).
struct HeatmapScreenPoint: Equatable {
    var x: Double
    var y: Double

    func distance(to other: HeatmapScreenPoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// Platform-free helpers for drawing a projected heat line: thin near-duplicate
/// screen points so we do not stroke zero-length segments, interpolate a color
/// at a fraction along gradient stops, and cull segments well outside a rectangle.
enum HeatmapStrokeGeometry {
    /// Drop a projected point closer than this (in points) to the last kept one.
    static let defaultMinPixelSpacing = 1.5

    /// Indices into `points` to keep after thinning. Always keeps the first and
    /// last point when they exist. Intermediate points closer than `minSpacing`
    /// to the last kept point are dropped.
    static func thinScreenPoints(_ points: [HeatmapScreenPoint],
                                 minSpacing: Double = defaultMinPixelSpacing) -> [Int] {
        guard !points.isEmpty else { return [] }
        if points.count == 1 { return [0] }
        let spacing = max(0, minSpacing)
        var kept: [Int] = [0]
        let lastIndex = points.count - 1
        for i in 1..<lastIndex {
            if points[i].distance(to: points[kept[kept.count - 1]]) >= spacing {
                kept.append(i)
            }
        }
        if kept[kept.count - 1] != lastIndex {
            kept.append(lastIndex)
        }
        return kept
    }

    /// Color at a 0...1 fraction along a gradient, interpolating in OKLab between
    /// the surrounding stops. Locations must be the same count as colors and
    /// monotonically increasing. Empty input yields a mid-gray.
    static func color(at fraction: Double,
                      colors: [RGBColor],
                      locations: [Double]) -> RGBColor {
        guard !colors.isEmpty else { return RGBColor(r: 0.5, g: 0.5, b: 0.5) }
        guard colors.count == locations.count, colors.count >= 2 else { return colors[0] }
        let t = min(1, max(0, fraction))
        if t <= locations[0] { return colors[0] }
        let last = locations.count - 1
        if t >= locations[last] { return colors[last] }
        var i = 0
        while i < last - 1, locations[i + 1] < t {
            i += 1
        }
        let lo = locations[i]
        let hi = locations[i + 1]
        let span = hi - lo
        let f = span > 1e-12 ? (t - lo) / span : 0
        if f <= 1e-12 { return colors[i] }
        if f >= 1 - 1e-12 { return colors[i + 1] }
        return RGBColor.lerpOKLab(colors[i], colors[i + 1], t: f)
    }

    /// Conservative visibility test: false only when the segment is completely
    /// to one side of the rectangle (both endpoints left, right, above, or below).
    /// A segment that crosses the rectangle, or is inside it, returns true.
    static func segmentMayBeVisible(x0: Double, y0: Double,
                                    x1: Double, y1: Double,
                                    minX: Double, minY: Double,
                                    maxX: Double, maxY: Double) -> Bool {
        if x0 < minX && x1 < minX { return false }
        if x0 > maxX && x1 > maxX { return false }
        if y0 < minY && y1 < minY { return false }
        if y0 > maxY && y1 > maxY { return false }
        return true
    }
}
