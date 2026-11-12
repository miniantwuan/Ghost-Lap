import XCTest
@testable import GhostLane

final class HeatmapStrokeGeometryTests: XCTestCase {

    func testThinScreenPointsKeepsFirstAndLastAndDropsCloseIntermediates() {
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints([]), [])
        let one = [HeatmapScreenPoint(x: 3, y: 4)]
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints(one), [0])

        // Two points closer than 1.5 px: still keep both (first and last).
        let closePair = [
            HeatmapScreenPoint(x: 0, y: 0),
            HeatmapScreenPoint(x: 0.5, y: 0),
        ]
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints(closePair), [0, 1])

        // 0, 0.4, 0.8, 2.0, 2.2, 10 along x. From 0: 0.4 and 0.8 drop (< 1.5),
        // 2.0 is kept, 2.2 drops, last 10 is always kept.
        let points: [HeatmapScreenPoint] = [0, 0.4, 0.8, 2.0, 2.2, 10].map {
            HeatmapScreenPoint(x: $0, y: 0)
        }
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints(points), [0, 3, 5])
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints(points).first, 0)
        XCTAssertEqual(HeatmapStrokeGeometry.thinScreenPoints(points).last, points.count - 1)
    }

    func testThinScreenPointsCustomSpacingAndMonotonicIndices() {
        var points: [HeatmapScreenPoint] = []
        for i in 0..<50 {
            points.append(HeatmapScreenPoint(x: Double(i) * 0.4, y: Double(i) * 0.1))
        }
        let kept = HeatmapStrokeGeometry.thinScreenPoints(points, minSpacing: 1.5)
        XCTAssertEqual(kept.first, 0)
        XCTAssertEqual(kept.last, 49)
        for i in 1..<kept.count {
            XCTAssertGreaterThan(kept[i], kept[i - 1])
        }
        // Intermediate kept points (except the mandatory last) are at least 1.5 apart.
        for i in 1..<(kept.count - 1) {
            let d = points[kept[i]].distance(to: points[kept[i - 1]])
            XCTAssertGreaterThanOrEqual(d, 1.5 - 1e-12)
        }
        XCTAssertLessThan(kept.count, points.count)
        XCTAssertGreaterThan(kept.count, 5)
    }

    func testColorAtFractionMatchesStopsAndInterpolatesInOKLab() {
        let colors = [
            RGBColor(r: 1, g: 0, b: 0),
            RGBColor(r: 0, g: 1, b: 0),
            RGBColor(r: 0, g: 0, b: 1),
        ]
        let locations = [0.0, 0.5, 1.0]
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 0, colors: colors, locations: locations), colors[0])
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 0.5, colors: colors, locations: locations), colors[1])
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 1, colors: colors, locations: locations), colors[2])
        // Out of range is clamped to the ends.
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: -0.2, colors: colors, locations: locations), colors[0])
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 1.4, colors: colors, locations: locations), colors[2])

        let mid = HeatmapStrokeGeometry.color(at: 0.25, colors: colors, locations: locations)
        let expected = RGBColor.lerpOKLab(colors[0], colors[1], t: 0.5)
        XCTAssertEqual(mid.r, expected.r, accuracy: 1e-9)
        XCTAssertEqual(mid.g, expected.g, accuracy: 1e-9)
        XCTAssertEqual(mid.b, expected.b, accuracy: 1e-9)

        // Empty / degenerate.
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 0.3, colors: [], locations: []),
                       RGBColor(r: 0.5, g: 0.5, b: 0.5))
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 0.3,
                                                   colors: [colors[0]],
                                                   locations: [0]),
                       colors[0])
    }

    func testColorAtUsesTheSameRampStopsAsTheLegend() {
        let stops = SpeedHeatmap.ramp
        let n = stops.count
        let locations = (0..<n).map { Double($0) / Double(n - 1) }
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 0, colors: stops, locations: locations),
                       SpeedHeatmap.rampColor(normalized: 0))
        XCTAssertEqual(HeatmapStrokeGeometry.color(at: 1, colors: stops, locations: locations),
                       SpeedHeatmap.rampColor(normalized: 1))
        let mid = HeatmapStrokeGeometry.color(at: 0.5, colors: stops, locations: locations)
        let rampMid = SpeedHeatmap.rampColor(normalized: 0.5)
        XCTAssertEqual(mid.r, rampMid.r, accuracy: 1e-9)
        XCTAssertEqual(mid.g, rampMid.g, accuracy: 1e-9)
        XCTAssertEqual(mid.b, rampMid.b, accuracy: 1e-9)
    }

    func testSegmentCullingRejectsOnlyWellOutsideRectangles() {
        // Rect (0,0)–(10,10).
        XCTAssertTrue(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: 1, y0: 1, x1: 2, y1: 2, minX: 0, minY: 0, maxX: 10, maxY: 10))
        XCTAssertTrue(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: -5, y0: 5, x1: 15, y1: 5, minX: 0, minY: 0, maxX: 10, maxY: 10),
                      "a segment that crosses the rect must be visible")
        XCTAssertTrue(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: -1, y0: -1, x1: 11, y1: 11, minX: 0, minY: 0, maxX: 10, maxY: 10))
        XCTAssertFalse(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: -8, y0: 2, x1: -4, y1: 8, minX: 0, minY: 0, maxX: 10, maxY: 10),
                       "entirely to the left")
        XCTAssertFalse(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: 12, y0: 2, x1: 20, y1: 8, minX: 0, minY: 0, maxX: 10, maxY: 10),
                       "entirely to the right")
        XCTAssertFalse(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: 2, y0: -8, x1: 8, y1: -2, minX: 0, minY: 0, maxX: 10, maxY: 10),
                       "entirely above")
        XCTAssertFalse(HeatmapStrokeGeometry.segmentMayBeVisible(
            x0: 2, y0: 12, x1: 8, y1: 20, minX: 0, minY: 0, maxX: 10, maxY: 10),
                       "entirely below")
    }
}
