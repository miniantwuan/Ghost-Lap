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
        for vertex in result.vertices {
            let key = String(format: "%.3f-%.3f-%.3f", vertex.rgb.r, vertex.rgb.g, vertex.rgb.b)
            unique.insert(key)
        }
        XCTAssertGreaterThan(unique.count, 9, "got \(unique.count) distinct vertex colors")
        XCTAssertGreaterThanOrEqual(result.vertices.count, 20)
        XCTAssertTrue(result.hasPath)
    }

    func testLegendRampHasSmoothEndpoints() {
        XCTAssertEqual(SpeedHeatmap.ramp.first, SpeedHeatmap.rampColor(normalized: 0))
        XCTAssertEqual(SpeedHeatmap.ramp.last, SpeedHeatmap.rampColor(normalized: 1))
        let mid = SpeedHeatmap.rampColor(normalized: 0.5)
        XCTAssertNotEqual(mid, SpeedHeatmap.ramp.first)
        XCTAssertNotEqual(mid, SpeedHeatmap.ramp.last)
    }

    func testOKLabRoundTripAndLerpMidpoint() {
        for color in SpeedHeatmap.ramp {
            let back = RGBColor.from(okLab: color.okLab)
            XCTAssertEqual(back.r, color.r, accuracy: 0.01)
            XCTAssertEqual(back.g, color.g, accuracy: 0.01)
            XCTAssertEqual(back.b, color.b, accuracy: 0.01)
        }
        let mid = RGBColor.lerpOKLab(SpeedHeatmap.ramp[0], SpeedHeatmap.ramp[1], t: 0.5)
        let d0 = mid.perceptualDistance(to: SpeedHeatmap.ramp[0])
        let d1 = mid.perceptualDistance(to: SpeedHeatmap.ramp[1])
        XCTAssertEqual(d0, d1, accuracy: 0.01, "OKLab midpoint should sit halfway perceptually")
    }

    func testRampIsPerceptuallySmoothAndLegendMatches() {
        let swatches = SpeedHeatmap.legendSwatchColors(count: 25)
        XCTAssertEqual(swatches.count, 25)
        XCTAssertEqual(swatches.first, SpeedHeatmap.rampColor(normalized: 0))
        XCTAssertEqual(swatches.last, SpeedHeatmap.rampColor(normalized: 1))
        XCTAssertEqual(swatches[12], SpeedHeatmap.rampColor(normalized: 0.5))

        var distances: [Double] = []
        for i in 0..<(swatches.count - 1) {
            let a = swatches[i], b = swatches[i + 1]
            // OKLab keeps steps even; sRGB channels can move more around yellow→green.
            XCTAssertLessThan(abs(a.r - b.r), 0.22, "red channel jump at step \(i)")
            XCTAssertLessThan(abs(a.g - b.g), 0.22, "green channel jump at step \(i)")
            XCTAssertLessThan(abs(a.b - b.b), 0.22, "blue channel jump at step \(i)")
            let d = a.perceptualDistance(to: b)
            XCTAssertGreaterThan(d, 0.0005)
            XCTAssertLessThan(d, 0.08, "perceptual jump at step \(i): \(d)")
            distances.append(d)
        }
        let mean = distances.reduce(0, +) / Double(distances.count)
        for d in distances {
            XCTAssertLessThan(d, mean * 3.5, "ramp steps should be roughly even; mean \(mean)")
        }
        // Ends of the scale stay visually distinct (slow red-orange vs fast blue).
        XCTAssertGreaterThan(swatches.first!.perceptualDistance(to: swatches.last!), 0.25)
    }

    func testHundredMeterWindowPreservesAShortDipThatAQuarterMileFlattens() {
        // 40 m segments: mostly 70 mph, a 160 m (4-segment) dip to 50 mph in the middle.
        var values: [Double?] = Array(repeating: 70, count: 16)
        values += Array(repeating: 50, count: 4)
        values += Array(repeating: 70, count: 16)
        let lengths = Array(repeating: 40.0, count: 36)
        let tight = SpeedHeatmap.distanceWeightedAverage(values: values, lengths: lengths,
                                                         windowMeters: SpeedHeatmap.rollingWindowMeters)
        let wide = SpeedHeatmap.distanceWeightedAverage(values: values, lengths: lengths,
                                                        windowMeters: SpeedHeatmap.legacyRollingWindowMeters)
        let dip = 16  // first dipped segment
        let tightDip = tight[dip + 1] ?? 70
        let wideDip = wide[dip + 1] ?? 70
        XCTAssertLessThan(tightDip, 58, "100 m window should keep a 160 m dip visible, got \(tightDip)")
        XCTAssertGreaterThan(wideDip, tightDip + 3,
                             "a quarter-mile window should flatten the same dip more than 100 m does")
        // Far from the dip, both windows keep the plateau.
        XCTAssertEqual(tight[2] ?? -1, 70, accuracy: 1)
        XCTAssertEqual(wide[2] ?? -1, 70, accuracy: 1)
    }

    func testVerticesSampleAboutEveryEightyMetersAndBlendColor() {
        var mph: [Double] = []
        for i in 0..<50 {
            mph.append(50 + Double(i) * 30.0 / 49.0)
        }
        // Long 150 m GPS steps should be subdivided at maxVertexSpacing (80 m).
        let result = SpeedHeatmap.build(points: breadcrumbs(speedsMph: mph, stepMeters: 150))
        XCTAssertTrue(result.hasPath)
        let verts = result.vertices
        XCTAssertGreaterThan(verts.count, 50, "150 m steps should gain intermediate vertices")
        var maxStep = 0.0
        for i in 1..<verts.count {
            let step = verts[i].distanceMeters - verts[i - 1].distanceMeters
            maxStep = max(maxStep, step)
            XCTAssertLessThanOrEqual(step, SpeedHeatmap.maxVertexSpacingMeters + 12)
            XCTAssertGreaterThanOrEqual(step, 3)
        }
        XCTAssertLessThanOrEqual(maxStep, SpeedHeatmap.maxVertexSpacingMeters + 12)
        // Color actually changes along the path instead of holding one plateau.
        XCTAssertGreaterThan(verts.first!.rgb.perceptualDistance(to: verts.last!.rgb), 0.15)
        XCTAssertGreaterThan(result.strokes.count, 9)
        // A mid-path slice used by a chip returns interpolated ends inside the range.
        let midLo = result.vertices.first!.distanceMeters + 400
        let midHi = midLo + 500
        let slice = result.vertices(from: midLo, to: midHi)
        XCTAssertGreaterThanOrEqual(slice.count, 2)
        XCTAssertEqual(slice.first!.distanceMeters, midLo, accuracy: 1)
        XCTAssertEqual(slice.last!.distanceMeters, midHi, accuracy: 1)
    }

    func testRunsSplitOnMissingSpeed() {
        // Two valid stretches with a dt=0, no-speed hole between them.
        var pts: [BreadcrumbPoint] = []
        var t = 0.0
        for i in 0..<6 {
            pts.append(BreadcrumbPoint(lat: 40 + Double(i) * 0.001, lon: -74, t: t, speed: nil))
            t += 10
        }
        pts.append(BreadcrumbPoint(lat: 40.006, lon: -74, t: t, speed: nil))
        pts.append(BreadcrumbPoint(lat: 40.007, lon: -74, t: t, speed: nil)) // dt = 0, no speed
        t += 10
        for i in 8..<13 {
            pts.append(BreadcrumbPoint(lat: 40 + Double(i) * 0.001, lon: -74, t: t, speed: nil))
            t += 10
        }
        let result = SpeedHeatmap.build(points: pts)
        XCTAssertGreaterThanOrEqual(result.runs.count, 2, "a nil-speed hole should start a new run")
        for run in result.runs {
            XCTAssertGreaterThanOrEqual(run.vertices.count, 2)
        }
    }

    func testSlowestStopIsRedOrangeNotPoliceRed() {
        XCTAssertEqual(SpeedHeatmap.rampHexes[0], SpeedHeatmap.slowestStopHex)
        XCTAssertEqual(SpeedHeatmap.slowestStopHex, 0xE8501E)
        XCTAssertEqual(SpeedHeatmap.ramp.first, RGBColor(hex: SpeedHeatmap.slowestStopHex))
        let slow = SpeedHeatmap.ramp[0]
        XCTAssertGreaterThan(slow.hueDegrees, 8)
        XCTAssertLessThan(slow.hueDegrees, 30, "slowest stop should sit in the orange-red hues, got \(slow.hueDegrees)")
        let police = RGBColor(r: ColorContrast.warning.r, g: ColorContrast.warning.g, b: ColorContrast.warning.b)
        let report = RGBColor(r: ColorContrast.reportFill.r, g: ColorContrast.reportFill.g, b: ColorContrast.reportFill.b)
        XCTAssertGreaterThan(RGBColor.circularHueDelta(slow.hueDegrees, police.hueDegrees), 15)
        XCTAssertGreaterThan(slow.perceptualDistance(to: police), 0.08)
        XCTAssertGreaterThan(slow.perceptualDistance(to: report), 0.10)
        // Switching to true red is a one-line change of slowestStopHex.
        XCTAssertEqual(SpeedHeatmap.rampHexes.first, SpeedHeatmap.slowestStopHex)
    }

    func testRampStopsHaveDistinctHuesAndMidIsGreen() {
        let stops = SpeedHeatmap.ramp
        XCTAssertEqual(stops.count, SpeedHeatmap.rampHexes.count)
        XCTAssertGreaterThanOrEqual(stops.count, 5)
        for i in 0..<(stops.count - 1) {
            let d = RGBColor.circularHueDelta(stops[i].hueDegrees, stops[i + 1].hueDegrees)
            XCTAssertGreaterThan(d, 15, "stops \(i) and \(i + 1): \(stops[i].hueDegrees) vs \(stops[i + 1].hueDegrees)")
            XCTAssertFalse(SpeedHeatmap.colorsNearlyEqual(stops[i], stops[i + 1]))
        }
        let mid = SpeedHeatmap.rampColor(normalized: 0.5)
        XCTAssertGreaterThan(mid.g, mid.r)
        XCTAssertGreaterThan(mid.g, mid.b)
        let fast = SpeedHeatmap.ramp.last!
        XCTAssertGreaterThan(fast.b, fast.r)
        XCTAssertGreaterThan(fast.b, 0.7)
        XCTAssertGreaterThan(fast.hueDegrees, 180)
        XCTAssertLessThan(fast.hueDegrees, 270, "fast end should be blue, not indigo/purple")
    }

    func testNormalizationDirectionSlowIsWarmFastIsBlue() {
        let scale = HeatmapScale(lowerMph: 45, upperMph: 85, bucketCount: 9)
        XCTAssertEqual(scale.normalized(45), 0, accuracy: 0.001)
        XCTAssertEqual(scale.normalized(85), 1, accuracy: 0.001)
        XCTAssertEqual(scale.normalized(65), 0.5, accuracy: 0.001)
        // Inverted scaling would paint 45 mph with the last (blue) stop.
        let slow = scale.color(forMph: 46)
        let mid = scale.color(forMph: 65)
        let fast = scale.color(forMph: 85)
        XCTAssertLessThan(slow.perceptualDistance(to: SpeedHeatmap.ramp[0]), 0.08)
        XCTAssertLessThan(fast.perceptualDistance(to: SpeedHeatmap.ramp.last!), 0.08)
        XCTAssertGreaterThan(mid.g, mid.r)
        XCTAssertGreaterThan(mid.g, mid.b)
        // Typical commute percentiles (46–85): 70 vs 86 must look clearly different,
        // and 70 should still be green/warm, not already blue.
        let c70 = scale.color(forMph: 70)
        let c86 = scale.color(forMph: 86)
        XCTAssertGreaterThan(RGBColor.circularHueDelta(c70.hueDegrees, c86.hueDegrees), 30)
        XCTAssertGreaterThan(c70.perceptualDistance(to: c86), 0.12)
        XCTAssertGreaterThan(c70.g, c70.b)
    }

    func testGradientLocationsUseThisPathNotParentRange() {
        var mph: [Double] = []
        for i in 0..<100 {
            mph.append(50 + Double(i) * 30.0 / 99.0)
        }
        let result = SpeedHeatmap.build(points: breadcrumbs(speedsMph: mph, stepMeters: 100))
        XCTAssertTrue(result.hasPath)
        let full = SpeedHeatmap.gradientStops(for: result.vertices)
        XCTAssertTrue(full.isUsable)
        XCTAssertEqual(full.locations.first ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(full.locations.last ?? -1, 1, accuracy: 1e-9)
        for i in 1..<full.locations.count {
            XCTAssertGreaterThan(full.locations[i], full.locations[i - 1], "not strictly increasing at \(i)")
        }
        // Evenly spaced samples → locations follow cumulative-distance fraction.
        let lastIndex = Double(full.locations.count - 1)
        XCTAssertGreaterThan(lastIndex, 10)
        for i in full.locations.indices {
            XCTAssertEqual(full.locations[i], Double(i) / lastIndex, accuracy: 0.03)
        }

        // A chip covering the first eighth must still span 0...1, not 0...0.125
        // (the parent-run locations that used to flatten the highlight).
        let start = result.vertices.first!.distanceMeters
        let end = start + (result.vertices.last!.distanceMeters - start) * 0.125
        let slice = result.vertices(from: start, to: end)
        XCTAssertGreaterThanOrEqual(slice.count, 2)
        if let parentEnd = slice.last?.location {
            XCTAssertLessThan(parentEnd, 0.3)
        }
        let stops = SpeedHeatmap.gradientStops(for: slice)
        XCTAssertTrue(stops.isUsable)
        XCTAssertEqual(stops.locations.first ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(stops.locations.last ?? -1, 1, accuracy: 1e-9)
        for i in 1..<stops.locations.count {
            XCTAssertGreaterThan(stops.locations[i], stops.locations[i - 1])
        }
    }

    func testSanitizeLocationsForcesZeroOneAndMonotonic() {
        let messy = [0.05, 0.05, 0.2, 0.2, 0.9]
        let out = SpeedHeatmap.sanitizeLocations(messy)
        XCTAssertEqual(out.first ?? -1, 0, accuracy: 1e-12)
        XCTAssertEqual(out.last ?? -1, 1, accuracy: 1e-12)
        for i in 1..<out.count {
            XCTAssertGreaterThan(out[i], out[i - 1])
            XCTAssertGreaterThanOrEqual(out[i], 0)
            XCTAssertLessThanOrEqual(out[i], 1)
        }
        let already = [0.0, 0.25, 0.5, 0.75, 1.0]
        XCTAssertEqual(SpeedHeatmap.sanitizeLocations(already), already)
    }

    func testColorSmoothSigmaIsInTheChosenRange() {
        XCTAssertGreaterThanOrEqual(SpeedHeatmap.colorSmoothSigmaMeters, 120)
        XCTAssertLessThanOrEqual(SpeedHeatmap.colorSmoothSigmaMeters, 150)
    }

    func testColorSmoothKillsFlickerOnANoisyCruise() {
        // 5 mi of 74 mph cruise, 40 m samples, ±2–3 mph per-point jitter
        // (the flicker Anthony would see on a highway run).
        let step = 40.0
        let count = Int((5.0 * RouteDistance.metersPerMile / step).rounded())
        var raw: [Double?] = []
        raw.reserveCapacity(count)
        for i in 0..<count {
            // Deterministic GPS-like jitter: about ±2.5 mph, not a slow wave.
            let jitter = 2.5 * ((i % 2 == 0) ? 1.0 : -1.0) + 0.6 * sin(Double(i) * 1.7)
            raw.append(74 + jitter)
        }
        let lengths = Array(repeating: step, count: count)
        let median = SpeedHeatmap.medianSmoothOptional(raw)
        let color = SpeedHeatmap.gaussianSmooth(values: median, lengths: lengths)
        let values = color.compactMap { $0 }
        XCTAssertEqual(values.count, count)

        // Residual wobble is well under 1 mph — not enough to flip green/cyan.
        let mean = values.reduce(0, +) / Double(values.count)
        let maxDev = values.map { abs($0 - mean) }.max() ?? 99
        XCTAssertLessThan(maxDev, 1.0, "max deviation after color smooth: \(maxDev)")

        // Sign changes of the first difference (above a 0.05 mph floor) are rare.
        // Alternating raw jitter changes sign almost every sample.
        func signChanges(_ series: [Double], floor: Double = 0.05) -> Int {
            var changes = 0
            var previous: Double?
            for i in 1..<series.count {
                let d = series[i] - series[i - 1]
                guard abs(d) >= floor else { continue }
                if let previous, previous * d < 0 { changes += 1 }
                previous = d
            }
            return changes
        }
        let rawValues = raw.compactMap { $0 }
        XCTAssertGreaterThan(signChanges(rawValues), count / 3)
        XCTAssertLessThan(signChanges(values), 8,
                          "color-smoothed cruise still flickers: \(signChanges(values)) sign changes")

        // Color index (normalized position on the ramp) is nearly constant.
        let scale = SpeedHeatmap.scale(mphValues: values)
        var crossings = 0
        var previousT = scale.normalized(values[0])
        let midT = 0.7
        for mph in values.dropFirst() {
            let t = scale.normalized(mph)
            if (previousT - midT) * (t - midT) < 0 { crossings += 1 }
            previousT = t
        }
        XCTAssertLessThanOrEqual(crossings, 1, "color index crossed a mid threshold \(crossings) times")
    }

    func testQuarterMileSlowdownStaysWarmAndCentered() {
        // 3 mi cruise at 76, a 0.25 mi dip to 50, then 3 mi cruise. 40 m samples.
        let step = 40.0
        let cruise = Int((3.0 * RouteDistance.metersPerMile / step).rounded())
        let dip = Int((0.25 * RouteDistance.metersPerMile / step).rounded())
        XCTAssertGreaterThanOrEqual(dip * Int(step), 350) // about 0.22 mi at least
        var raw: [Double?] = Array(repeating: 76, count: cruise)
        raw += Array(repeating: 50, count: dip)
        raw += Array(repeating: 76, count: cruise)
        let lengths = Array(repeating: step, count: raw.count)
        let median = SpeedHeatmap.medianSmoothOptional(raw)
        let color = SpeedHeatmap.gaussianSmooth(values: median, lengths: lengths)
        let values = color.compactMap { $0 }
        XCTAssertEqual(values.count, raw.count)

        // No lag: the minimum sits at the true dip center, within 50 m.
        let trueCenter = Double(cruise) * step + Double(dip) * step / 2
        var minValue = Double.greatestFiniteMagnitude
        var minIndex = 0
        for (i, v) in values.enumerated() {
            if v < minValue {
                minValue = v
                minIndex = i
            }
        }
        let minAt = Double(minIndex) * step + step / 2
        XCTAssertLessThan(abs(minAt - trueCenter), 50,
                          "min at \(minAt) m, true center \(trueCenter) m")

        // The dip still reaches warm colors (red-orange / orange / yellow).
        // Percentiles come from the color-smoothed series, so the ramp spans it.
        let scale = SpeedHeatmap.scale(mphValues: values)
        let t = scale.normalized(minValue)
        XCTAssertLessThan(t, 0.35, "dip t=\(t) mph=\(minValue) should be on the warm half")
        let warm = scale.color(forMph: minValue)
        XCTAssertLessThan(warm.hueDegrees, 80, "dip hue \(warm.hueDegrees) should be warm")
        XCTAssertGreaterThan(warm.r, warm.b)
        // A 0.25 mi dip must not be flattened to cruise.
        XCTAssertLessThan(minValue, 62, "0.25 mi dip flattened to \(minValue) mph")
        XCTAssertGreaterThan(minValue, 48) // Gaussian shallows it a little, not below the floor
    }

    func testGradientStopsDedupeUnderFiveMetersAndStayMonotonic() {
        // Midpoints every ~1–3 m should be dropped; first and last always kept.
        // Distances along a meridian: 1 deg ≈ 111_320 m.
        func vertex(meters: Double, mph: Double, location: Double) -> HeatmapVertex {
            let deg = meters / 111_320.0
            return HeatmapVertex(point: GeoPoint(latitude: 40 + deg, longitude: -74),
                                 mph: mph,
                                 rgb: SpeedHeatmap.rampColor(normalized: (mph - 50) / 30),
                                 location: location,
                                 distanceMeters: meters)
        }
        let verts: [HeatmapVertex] = [
            vertex(meters: 0, mph: 50, location: 0),
            vertex(meters: 2, mph: 52, location: 0.05),     // drop (< 5 m from first)
            vertex(meters: 3, mph: 53, location: 0.08),     // drop
            vertex(meters: 20, mph: 60, location: 0.4),     // keep
            vertex(meters: 22, mph: 62, location: 0.45),    // drop (< 5 m from 20)
            vertex(meters: 40, mph: 70, location: 1),       // last, keep
        ]
        let stops = SpeedHeatmap.gradientStops(for: verts)
        XCTAssertTrue(stops.isUsable)
        XCTAssertEqual(stops.points.count, 3, "expected first, 20 m, last; got \(stops.points.count)")
        XCTAssertEqual(stops.colors.count, stops.points.count)
        XCTAssertEqual(stops.mph.count, stops.points.count)
        XCTAssertEqual(stops.locations.count, stops.points.count)
        // First and last coordinates preserved.
        XCTAssertEqual(stops.points.first!.latitude, verts.first!.point.latitude, accuracy: 1e-9)
        XCTAssertEqual(stops.points.last!.latitude, verts.last!.point.latitude, accuracy: 1e-9)
        XCTAssertEqual(stops.mph.last ?? -1, 70, accuracy: 0.01)
        // No zero-length or under-5 m steps, except we always keep first+last
        // (here the kept intermediates are 20 m and 20 m apart).
        for i in 1..<stops.points.count {
            let d = stops.points[i - 1].distance(to: stops.points[i])
            XCTAssertGreaterThanOrEqual(d, SpeedHeatmap.minGradientStepMeters - 0.1, "step \(i) is \(d) m")
        }
        XCTAssertEqual(stops.locations.first ?? -1, 0, accuracy: 1e-12)
        XCTAssertEqual(stops.locations.last ?? -1, 1, accuracy: 1e-12)
        for i in 1..<stops.locations.count {
            XCTAssertGreaterThan(stops.locations[i], stops.locations[i - 1])
        }

        // A two-point path shorter than 5 m still keeps both ends.
        let short = SpeedHeatmap.gradientStops(for: [
            vertex(meters: 0, mph: 50, location: 0),
            vertex(meters: 3, mph: 60, location: 0.2), // parent location ignored
        ])
        XCTAssertTrue(short.isUsable)
        XCTAssertEqual(short.points.count, 2)
        XCTAssertEqual(short.locations, [0, 1])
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
