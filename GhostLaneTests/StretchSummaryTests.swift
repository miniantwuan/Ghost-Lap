import XCTest
@testable import GhostLane

final class StretchSummaryTests: XCTestCase {
    /// Straight north-south line, one sample every ~111 m (0.001 degree).
    private func line(count: Int, secondsPerPoint: Double, speed: Double? = nil) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            BreadcrumbPoint(lat: 40.0 + Double(i) * 0.001, lon: -74.0,
                            t: Double(i) * secondsPerPoint, speed: speed)
        }
    }

    func testMidStretchTimeDistanceAverageAndTopSpeed() throws {
        // 11 points, 10 s apart, stored 20 m/s. First-to-last is ~1112 m in 100 s.
        let points = line(count: 11, secondsPerPoint: 10, speed: 20)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(points))
        let start = profile.length * 0.25
        let end = profile.length * 0.75
        let stats = StretchSummary.stats(points: points,
                                         startMeters: start,
                                         endMeters: end,
                                         ghostSeconds: 40,
                                         mphValues: [30, 40, 50])
        let expectedDuration = profile.elapsed(atDistance: end) - profile.elapsed(atDistance: start)
        XCTAssertEqual(stats.duration, expectedDuration, accuracy: 0.05)
        XCTAssertEqual(stats.distanceMeters, end - start, accuracy: 0.01)
        XCTAssertEqual(stats.averageSpeedMps!, stats.distanceMeters / stats.duration, accuracy: 0.001)
        XCTAssertEqual(stats.topSpeedMps!, 20, accuracy: 0.001)
        XCTAssertEqual(stats.ghostDelta!, expectedDuration - 40, accuracy: 0.05)
        // Legend is exactly the heatmap legend of the supplied highlight speeds.
        let expectedScale = SpeedHeatmap.scale(mphValues: [30, 40, 50])
        XCTAssertEqual(stats.scale, expectedScale)
        XCTAssertEqual(stats.legend, SpeedHeatmap.legend(for: expectedScale))
    }

    func testNoGhostLeavesDeltaNil() throws {
        let points = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(points))
        let stats = StretchSummary.stats(points: points,
                                         startMeters: 0,
                                         endMeters: profile.length,
                                         ghostSeconds: nil)
        XCTAssertNil(stats.ghostDelta)
        XCTAssertGreaterThan(stats.duration, 0)
    }

    func testTinyStretchIsFiniteAndDoesNotCrash() throws {
        let points = line(count: 11, secondsPerPoint: 10, speed: 15)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(points))
        let mid = profile.length / 2
        let stats = StretchSummary.stats(points: points,
                                         startMeters: mid,
                                         endMeters: mid + 8,
                                         ghostSeconds: 0.2,
                                         mphValues: [42])
        XCTAssertEqual(stats.distanceMeters, 8, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(stats.duration, 0)
        XCTAssertTrue(stats.duration.isFinite)
        XCTAssertEqual(stats.ghostDelta!, stats.duration - 0.2, accuracy: 0.05)
        // A single mph sample produces a degenerate (narrow) scale; legend still has labels.
        XCTAssertFalse(stats.legend.lowLabel.isEmpty)
        XCTAssertFalse(stats.legend.highLabel.isEmpty)
        XCTAssertEqual(stats.legend, SpeedHeatmap.legend(for: stats.scale))
    }

    func testStretchAtTheStartIncludesTheFirstPoint() throws {
        let points = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(points))
        let end = profile.length / 4
        let stats = StretchSummary.stats(points: points,
                                         startMeters: 0,
                                         endMeters: end,
                                         ghostSeconds: 20)
        XCTAssertEqual(stats.duration, profile.elapsed(atDistance: end), accuracy: 0.05)
        XCTAssertEqual(stats.distanceMeters, end, accuracy: 0.01)
        let sliced = StretchSummary.slice(points, from: 0, to: end)
        XCTAssertGreaterThanOrEqual(sliced.count, 2)
        XCTAssertEqual(sliced.first!.t, 0, accuracy: 0.01)
        XCTAssertEqual(sliced.first!.lat, points[0].lat, accuracy: 1e-8)
    }

    func testStretchAtTheEndIncludesTheLastPoint() throws {
        let points = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(points))
        let start = profile.length * 0.75
        let stats = StretchSummary.stats(points: points,
                                         startMeters: start,
                                         endMeters: profile.length,
                                         ghostSeconds: 30)
        let expected = profile.elapsed(atDistance: profile.length) - profile.elapsed(atDistance: start)
        XCTAssertEqual(stats.duration, expected, accuracy: 0.05)
        XCTAssertEqual(stats.distanceMeters, profile.length - start, accuracy: 0.01)
        let sliced = StretchSummary.slice(points, from: start, to: profile.length)
        XCTAssertGreaterThanOrEqual(sliced.count, 2)
        XCTAssertEqual(sliced.last!.t, points.last!.t, accuracy: 0.01)
        XCTAssertEqual(sliced.last!.lat, points.last!.lat, accuracy: 1e-8)
    }

    func testRecoloredVerticesMatchTheLegendScale() {
        let scale = SpeedHeatmap.scale(mphValues: [10, 20, 30, 40, 50, 60, 70])
        let low = HeatmapVertex(point: GeoPoint(latitude: 40, longitude: -74),
                                mph: scale.lowerMph, rgb: RGBColor(r: 0, g: 0, b: 0),
                                location: 0, distanceMeters: 0)
        let high = HeatmapVertex(point: GeoPoint(latitude: 40.01, longitude: -74),
                                 mph: scale.upperMph, rgb: RGBColor(r: 1, g: 1, b: 1),
                                 location: 1, distanceMeters: 100)
        let painted = StretchSummary.recolored([low, high], scale: scale)
        XCTAssertEqual(painted[0].rgb, scale.color(forMph: scale.lowerMph))
        XCTAssertEqual(painted[1].rgb, scale.color(forMph: scale.upperMph))
        // Ends of a non-degenerate scale are the ramp ends, same as the legend bar.
        XCTAssertFalse(scale.isDegenerate)
        XCTAssertEqual(painted[0].rgb, SpeedHeatmap.rampColor(normalized: 0))
        XCTAssertEqual(painted[1].rgb, SpeedHeatmap.rampColor(normalized: 1))
    }

    func testEmptyPointsYieldZeroFiniteStats() {
        let stats = StretchSummary.stats(points: [],
                                         startMeters: 0,
                                         endMeters: 100,
                                         ghostSeconds: 10)
        XCTAssertEqual(stats.duration, 0)
        XCTAssertEqual(stats.distanceMeters, 100)
        XCTAssertNil(stats.averageSpeedMps)
        XCTAssertNil(stats.topSpeedMps)
        XCTAssertEqual(stats.ghostDelta!, -10, accuracy: 0.001)
        XCTAssertEqual(stats.legend, SpeedHeatmap.legend(for: stats.scale))
    }
}
