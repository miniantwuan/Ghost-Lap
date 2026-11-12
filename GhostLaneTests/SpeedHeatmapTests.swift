import XCTest
@testable import GhostLane

final class SpeedHeatmapTests: XCTestCase {

    func testHighwayDriveSeparates70From86() {
        var mph: [Double] = []
        for i in 0...32 {
            mph.append(70 + Double(i) * 16.0 / 32.0)
        }
        let scale = SpeedHeatmap.scale(mphValues: mph)
        XCTAssertEqual(scale.lowerMph, 70, accuracy: 1.5)
        XCTAssertEqual(scale.upperMph, 86, accuracy: 1.5)
        XCTAssertFalse(scale.isDegenerate)

        let c70 = scale.color(forMph: 70)
        let c86 = scale.color(forMph: 86)
        let hueGap = RGBColor.circularHueDelta(c70.hueDegrees, c86.hueDegrees)
        XCTAssertGreaterThan(hueGap, 40, "70 mph and 86 mph should land on clearly different hues")
        XCTAssertGreaterThanOrEqual(abs(scale.bucketIndex(70) - scale.bucketIndex(86)), 6)

        // Mid-highway speeds should also separate on this drive's scale.
        let wide = SpeedHeatmap.scale(mphValues: stride(from: 65.0, through: 86.0, by: 0.5).map { $0 })
        XCTAssertGreaterThanOrEqual(abs(wide.bucketIndex(86) - wide.bucketIndex(65)), 6)
        XCTAssertGreaterThanOrEqual(abs(wide.bucketIndex(78) - wide.bucketIndex(70)), 2)
        let midGap = RGBColor.circularHueDelta(wide.color(forMph: 70).hueDegrees,
                                               wide.color(forMph: 78).hueDegrees)
        XCTAssertGreaterThan(midGap, 20)
    }

    func testPercentileClampingIgnoresStoplightAtZero() {
        var mph: [Double] = [0]
        for i in 0..<20 {
            mph.append(70 + Double(i) * 16.0 / 19.0)
        }
        let scale = SpeedHeatmap.scale(mphValues: mph)
        XCTAssertGreaterThan(scale.lowerMph, 60, "a single 0 mph sample must not pull p5 down to a stop")
        XCTAssertEqual(scale.lowerMph, 70, accuracy: 3)
        XCTAssertEqual(scale.upperMph, 86, accuracy: 3)
        XCTAssertEqual(scale.normalized(0), 0, accuracy: 0.001)
        XCTAssertEqual(scale.bucketIndex(0), scale.bucketIndex(scale.lowerMph))
    }

    func testSmoothingRemovesSpikeButKeepsSustainedStep() {
        let spiked = [70.0, 70, 70, 120, 70, 70, 70]
        let smoothed = SpeedHeatmap.medianSmooth(spiked, window: 3)
        XCTAssertEqual(smoothed[3], 70, accuracy: 0.01)

        let stepped = [50.0, 50, 50, 50, 80, 80, 80, 80]
        let out = SpeedHeatmap.medianSmooth(stepped, window: 3)
        XCTAssertEqual(out[1], 50, accuracy: 0.01)
        XCTAssertEqual(out[6], 80, accuracy: 0.01)
        XCTAssertGreaterThan(out[5] - out[2], 20, "a sustained step should survive a 3-point median")
    }

    func testLegendLabelsUseRealMphAndHideRedundantMid() {
        let scale = HeatmapScale(lowerMph: 65.2, upperMph: 86.4, bucketCount: 9)
        let legend = SpeedHeatmap.legend(for: scale)
        XCTAssertEqual(legend.lowLabel, "65 mph")
        XCTAssertEqual(legend.highLabel, "86 mph")
        XCTAssertEqual(legend.midLabel, "76")
        XCTAssertTrue(legend.showsMid)
        XCTAssertEqual(legend.lowMph, 65.2, accuracy: 0.0001)
        XCTAssertEqual(legend.highMph, 86.4, accuracy: 0.0001)

        let tight = HeatmapScale(lowerMph: 70, upperMph: 71, bucketCount: 9)
        let compact = SpeedHeatmap.legend(for: tight)
        XCTAssertEqual(compact.lowLabel, "70 mph")
        XCTAssertEqual(compact.highLabel, "71 mph")
        XCTAssertFalse(compact.showsMid)
    }

    func testDegenerateRangeUsesASingleMidColor() {
        let scale = SpeedHeatmap.scale(mphValues: [54, 54.5, 55, 55.5, 56])
        XCTAssertTrue(scale.isDegenerate)
        XCTAssertEqual(scale.normalized(54), 0.5, accuracy: 0.001)
        XCTAssertEqual(scale.normalized(56), 0.5, accuracy: 0.001)
        XCTAssertEqual(scale.bucketIndex(54), scale.bucketIndex(56))
        XCTAssertEqual(scale.color(forMph: 54), scale.color(forMph: 56))
    }

    func testHeatmapOfHighwayPointsMatchesScaleAndFindsSlowestStretch() {
        // A slow stretch longer than the 0.25 mi rolling window, so the middle stays near 40 mph.
        var mph: [Double] = Array(repeating: 80, count: 8)
        mph += Array(repeating: 40, count: 10)
        mph += Array(repeating: 80, count: 8)
        let points = breadcrumbs(speedsMph: mph)
        let result = SpeedHeatmap.build(points: points)
        XCTAssertFalse(result.strokes.isEmpty)
        XCTAssertGreaterThan(result.scale.lowerMph, 35)
        XCTAssertLessThan(result.scale.lowerMph, 50)
        XCTAssertEqual(result.legend.lowLabel, "\(Int(result.scale.lowerMph.rounded())) mph")
        XCTAssertEqual(result.legend.highLabel, "\(Int(result.scale.upperMph.rounded())) mph")
        XCTAssertNotNil(result.slowest)
        XCTAssertEqual(result.slowest!.speedMph, 40, accuracy: 3)
        // The slow window sits in the middle of the path (8 fast + 10 slow + 8 fast, ~111 m steps).
        XCTAssertGreaterThan(result.slowest!.midpoint.latitude, 40.008)
        XCTAssertLessThan(result.slowest!.midpoint.latitude, 40.018)
    }


    func testDistanceWeightedAverageBlendsAStepOverAQuarterMile() throws {
        // 20 segments of 80 m (1,600 m total): first half 50 mph, second half 80 mph.
        let values: [Double?] = Array(repeating: 50, count: 10) + Array(repeating: 80, count: 10)
        let lengths = Array(repeating: 80.0, count: 20)
        let out = SpeedHeatmap.distanceWeightedAverage(values: values, lengths: lengths,
                                                       windowMeters: 0.25 * RouteDistance.metersPerMile)
        // Far from the step, plateaus stay put (half-window is ~201 m ≈ 2.5 segments).
        XCTAssertEqual(out[1] ?? -1, 50, accuracy: 1)
        XCTAssertEqual(out[18] ?? -1, 80, accuracy: 1)
        // At the step, the value is blended, not a hard jump.
        let left = try XCTUnwrap(out[9])
        let right = try XCTUnwrap(out[10])
        XCTAssertGreaterThan(left, 50)
        XCTAssertLessThan(left, 80)
        XCTAssertGreaterThan(right, 50)
        XCTAssertLessThan(right, 80)
        XCTAssertLessThan(left, right)
    }

    func testRollingAverageKeepsMedianKilledSpikeDown() {
        let spiked = [70.0, 70, 70, 120, 70, 70, 70]
        let median = SpeedHeatmap.medianSmooth(spiked, window: 3)
        XCTAssertEqual(median[3], 70, accuracy: 0.01)
        let lengths = Array(repeating: 40.0, count: 7)
        let rolled = SpeedHeatmap.distanceWeightedAverage(values: median.map { Optional($0) },
                                                          lengths: lengths)
        XCTAssertEqual(rolled[3] ?? -1, 70, accuracy: 0.5)
    }

    func testContinuousColorsDoNotQuantizeToNineSteps() {
        let scale = SpeedHeatmap.scale(mphValues: Array(stride(from: 65.0, through: 86.0, by: 0.5)))
        XCTAssertFalse(scale.isDegenerate)
        // Nearby highway speeds get different continuous colors, not the same 9-step bucket fill.
        XCTAssertNotEqual(scale.color(forMph: 70), scale.color(forMph: 72))
        XCTAssertNotEqual(scale.color(forMph: 70), scale.color(forBucket: scale.bucketIndex(70)),
                          "bucket color is quantized; route color must follow the continuous ramp")

        var mph: [Double] = []
        for i in 0..<40 {
            mph.append(65 + Double(i) * 21.0 / 39.0)
        }
        let result = SpeedHeatmap.build(points: breadcrumbs(speedsMph: mph, stepMeters: 80))
        var unique = Set<String>()
        for stroke in result.strokes {
            let key = String(format: "%.3f-%.3f-%.3f", stroke.rgb.r, stroke.rgb.g, stroke.rgb.b)
            unique.insert(key)
        }
        XCTAssertGreaterThan(unique.count, 9, "got \(unique.count) distinct colors")
        XCTAssertGreaterThan(result.strokes.count, 9)
    }

    func testLegendRampHasSmoothEndpoints() {
        XCTAssertEqual(SpeedHeatmap.ramp.first, SpeedHeatmap.rampColor(normalized: 0))
        XCTAssertEqual(SpeedHeatmap.ramp.last, SpeedHeatmap.rampColor(normalized: 1))
        let mid = SpeedHeatmap.rampColor(normalized: 0.5)
        XCTAssertNotEqual(mid, SpeedHeatmap.ramp.first)
        XCTAssertNotEqual(mid, SpeedHeatmap.ramp.last)
    }

    private func breadcrumbs(speedsMph: [Double]) -> [BreadcrumbPoint] {
        breadcrumbs(speedsMph: speedsMph, stepMeters: 0.001 * 111_320)
    }

    private func breadcrumbs(speedsMph: [Double], stepMeters: Double) -> [BreadcrumbPoint] {
        var pts = [BreadcrumbPoint(lat: 40, lon: -74, t: 0, speed: nil)]
        let stepDeg = stepMeters / 111_320.0
        for (i, mph) in speedsMph.enumerated() {
            pts.append(BreadcrumbPoint(
                lat: 40 + Double(i + 1) * stepDeg,
                lon: -74,
                t: Double(i + 1) * 10,
                speed: SpeedHeatmap.metersPerSecond(fromMph: mph)))
        }
        return pts
    }
}
