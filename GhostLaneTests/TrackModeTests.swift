import XCTest
@testable import GhostLane

final class TrackModeTests: XCTestCase {
    private let center = GeoPoint(latitude: 40.0, longitude: -75.0)
    private let radius = 100.0
    private let speed = 15.0
    private var period: Double { 2 * .pi * radius / speed }

    /// A point on the circle at angle θ (radians, counterclockwise from east).
    private func onCircle(_ theta: Double) -> GeoPoint {
        center.offset(east: radius * cos(theta), north: radius * sin(theta))
    }

    /// Start/finish on the east side, crossed going north (counterclockwise).
    private var startFinish: TrackLine {
        TrackLine.across(center: onCircle(0), headingDegrees: 0)
    }

    /// Sector line at angle θ: the counterclockwise heading there is θ + 90° (math) → compass 360 − deg(θ).
    private func sectorLine(_ theta: Double) -> TrackLine {
        let compass = TrackLine.normalized(-theta * 180 / .pi)
        return TrackLine.across(center: onCircle(theta), headingDegrees: compass)
    }

    /// 1 Hz fixes around the circle, starting at the south point (a quarter-lap out-lap).
    private func loop(seconds: Double, start theta0: Double = -.pi / 2, speedAt: ((Double) -> Double)? = nil,
                      dt: Double = 1) -> [BreadcrumbPoint] {
        var points: [BreadcrumbPoint] = []
        var t = 0.0, theta = theta0
        while t <= seconds {
            let v = speedAt?(t) ?? speed
            let p = onCircle(theta)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: v))
            theta += v * dt / radius
            t += dt
        }
        return points
    }

    private var firstCrossing: Double { (.pi / 2) * radius / speed }

    // MARK: Line crossing

    func testForwardCrossingCountsReverseDoesNot() {
        let line = TrackLine.across(center: center, headingDegrees: 0)  // east–west line, forward = north
        let south = center.offset(east: 0, north: -10)
        let north = center.offset(east: 0, north: 10)
        let forward = CrossingInterpolator.lineCrossing(from: south, at: 0, to: north, at: 2, line: line)
        XCTAssertNotNil(forward)
        XCTAssertEqual(forward?.time ?? -1, 1, accuracy: 0.01, "halfway, so halfway in time")
        XCTAssertEqual(forward?.fraction ?? -1, 0.5, accuracy: 0.01)
        XCTAssertNil(CrossingInterpolator.lineCrossing(from: north, at: 0, to: south, at: 2, line: line),
                     "reverse does not count")
        XCTAssertNotNil(CrossingInterpolator.lineCrossing(from: north, at: 0, to: south, at: 2, line: line.flipped()),
                        "flipping the line makes the other way forward")
        // Past the end of the 20 m line: no crossing.
        let wideS = center.offset(east: 15, north: -10), wideN = center.offset(east: 15, north: 10)
        XCTAssertNil(CrossingInterpolator.lineCrossing(from: wideS, at: 0, to: wideN, at: 2, line: line))
        // Same side both fixes: no crossing.
        XCTAssertNil(CrossingInterpolator.lineCrossing(from: north, at: 0,
                                                       to: center.offset(east: 3, north: 20), at: 1, line: line))
    }

    func testFixExactlyOnTheLineCountsOnce() {
        let line = TrackLine.across(center: center, headingDegrees: 0)
        let south = center.offset(east: 0, north: -10)
        let north = center.offset(east: 0, north: 10)
        let a = CrossingInterpolator.lineCrossing(from: south, at: 0, to: center, at: 1, line: line)
        let b = CrossingInterpolator.lineCrossing(from: center, at: 1, to: north, at: 2, line: line)
        XCTAssertEqual([a, b].compactMap { $0 }.count, 1)
    }

    func testDateVariantInterpolates() {
        let line = TrackLine.across(center: center, headingDegrees: 90)  // forward = east
        let t0 = Date(timeIntervalSince1970: 1_000)
        let hit = CrossingInterpolator.lineCrossing(from: (center.offset(east: -3, north: 0), t0),
                                                    to: (center.offset(east: 1, north: 0), t0.addingTimeInterval(1)),
                                                    line: line)
        XCTAssertEqual(hit?.time.timeIntervalSince(t0) ?? -1, 0.75, accuracy: 0.01)
    }

    func testLineBuilders() {
        let a = center.offset(east: -10, north: 0), b = center.offset(east: 10, north: 0)
        let line = TrackLine.between(a, b)
        XCTAssertEqual(line.headingDegrees, 180, accuracy: 0.5, "right-hand side of west→east is south")
        XCTAssertEqual(line.flipped().headingDegrees, 0, accuracy: 0.5)
        let across = TrackLine.across(center: center, headingDegrees: 45)
        XCTAssertEqual(across.widthMeters, 20, accuracy: 0.1, "about 20 m wide")
        XCTAssertEqual(across.center.distance(to: center), 0, accuracy: 0.05)
        XCTAssertEqual(TrackLine.normalized(-90), 270)
        XCTAssertEqual(TrackLine.normalized(450), 90)
    }

    // MARK: Laps

    func testLapsOnASyntheticOneHertzLoopAreWithinATenth() {
        let points = loop(seconds: firstCrossing + 3 * period + 5)
        let laps = LapTimer.laps(points: points, layout: TrackLayout(startFinish: startFinish))
        XCTAssertEqual(laps.count, 3, "out-lap and in-lap are not laps")
        XCTAssertEqual(laps.first?.start ?? -1, firstCrossing, accuracy: 0.1)
        for lap in laps {
            XCTAssertEqual(lap.duration, period, accuracy: 0.1)
            XCTAssertEqual(lap.distanceMeters, 2 * .pi * radius, accuracy: 3)
            XCTAssertEqual(lap.topSpeed ?? 0, speed, accuracy: 0.001)
            XCTAssertEqual(lap.sectors.count, 1, "no sector lines: one sector, the whole lap")
        }
        XCTAssertEqual(laps.map(\.number), [1, 2, 3])
    }

    func testSectorSplitsAreWithinATenthAndAddUp() {
        let layout = TrackLayout(startFinish: startFinish,
                                 sectors: [sectorLine(.pi / 2), sectorLine(.pi), sectorLine(3 * .pi / 2)])
        XCTAssertEqual(layout.sectorCount, 4)
        let laps = LapTimer.laps(points: loop(seconds: firstCrossing + 2 * period + 3), layout: layout)
        XCTAssertEqual(laps.count, 2)
        for lap in laps {
            XCTAssertEqual(lap.sectors.count, 4)
            for split in lap.sectors { XCTAssertEqual(split, period / 4, accuracy: 0.1) }
            XCTAssertEqual(lap.sectors.reduce(0, +), lap.duration, accuracy: 1e-9)
        }
    }

    func testSectorLimitIsThree() {
        let s = sectorLine(.pi)
        XCTAssertEqual(TrackLayout(startFinish: startFinish, sectors: [s, s, s, s]).sectors.count, 3)
    }

    func testDebounceIgnoresJitterOnTheLine() {
        let layout = TrackLayout(startFinish: TrackLine.across(center: center, headingDegrees: 0))
        func p(_ north: Double, _ t: Double) -> BreadcrumbPoint {
            let g = center.offset(east: 0, north: north)
            return BreadcrumbPoint(lat: g.latitude, lon: g.longitude, t: t)
        }
        // Forward, back, forward again within 3 s: one lap start, no lap.
        var timer = LapTimer(layout: layout)
        var events: [LapTimer.Event] = []
        for point in [p(-5, 0), p(4, 1), p(-3, 2), p(5, 3), p(30, 5)] { events += timer.feed(point) }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(timer.completedCount, 0)
        // A forward crossing 9 s after the start is still debounced; one after 10 s ends the lap.
        for point in [p(-5, 9.0), p(5, 9.4), p(-5, 15), p(5, 16)] { events += timer.feed(point) }
        XCTAssertEqual(timer.completedCount, 1, "the 9.2 s crossing is ignored, the 15.5 s one counts")
        XCTAssertEqual(timer.laps.first?.duration ?? 0, 15.5 - 5.0 / 9, accuracy: 0.01, "-5 → +4 m crosses at 5/9 s")
        XCTAssertEqual(LapTimer.minLapSeconds, 10)
    }

    func testMissedSectorLineLeavesNoSplits() {
        // A sector line far off the circle is never crossed: laps still count, without sector times.
        let layout = TrackLayout(startFinish: startFinish,
                                 sectors: [TrackLine.across(center: center.offset(east: 5_000, north: 0), headingDegrees: 0)])
        let laps = LapTimer.laps(points: loop(seconds: firstCrossing + 2 * period + 2), layout: layout)
        XCTAssertEqual(laps.count, 2)
        XCTAssertTrue(laps.allSatisfy { $0.sectors.isEmpty })
        XCTAssertNil(LapStats.theoreticalBest(laps, sectorCount: layout.sectorCount))
    }

    func testOutLapAndInLapAreExcludedAndPausedLapsDropped() {
        let points = loop(seconds: firstCrossing + 2 * period + period * 0.9)
        let laps = LapTimer.laps(points: points, layout: TrackLayout(startFinish: startFinish))
        XCTAssertEqual(laps.count, 2, "the last 0.9 lap is an in-lap")
        XCTAssertGreaterThan(laps[0].start, 0)
        let kept = LapStats.excludingPauses(laps, pauses: [DrivePause(start: laps[1].start + 5, end: laps[1].start + 9)])
        XCTAssertEqual(kept.map(\.number), [1])
    }

    func testTheoreticalBestIsTheSumOfBestSectors() {
        let laps = [
            Lap(number: 1, start: 0, end: 62, sectors: [20, 21, 21], topSpeed: nil, distanceMeters: 1_000),
            Lap(number: 2, start: 62, end: 122.5, sectors: [21, 19.5, 20], topSpeed: nil, distanceMeters: 1_000),
            Lap(number: 3, start: 122.5, end: 183, sectors: [19, 21, 20.5], topSpeed: nil, distanceMeters: 1_000),
            Lap(number: 4, start: 183, end: 240, sectors: [], topSpeed: nil, distanceMeters: 1_000),
        ]
        XCTAssertEqual(LapStats.theoreticalBest(laps, sectorCount: 3) ?? 0, 19 + 19.5 + 20, accuracy: 1e-9)
        XCTAssertEqual(LapStats.best(laps)?.number, 4)
        XCTAssertEqual(LapStats.bestSectors(laps, sectorCount: 3), [19, 19.5, 20])
        XCTAssertNil(LapStats.theoreticalBest([], sectorCount: 3))
        let single = [Lap(number: 1, start: 0, end: 50, sectors: [50], topSpeed: nil, distanceMeters: 1)]
        XCTAssertEqual(LapStats.theoreticalBest(single, sectorCount: 1), 50, "no sector lines: the best lap")
    }

    // MARK: Delta by distance

    func testDeltaIsMeasuredAtTheSameDistanceIntoTheLap() {
        let layout = TrackLayout(startFinish: startFinish)
        let fast = loop(seconds: firstCrossing + period + 3)
        let fastLap = LapTimer.laps(points: fast, layout: layout)[0]
        let profile = LapProfile.build(LapGeometry.slice(fast, from: fastLap.start, to: fastLap.end))!
        XCTAssertEqual(profile.duration, fastLap.duration, accuracy: 1e-9)
        XCTAssertEqual(profile.length, 2 * .pi * radius, accuracy: 3)
        // 300 m in at 14 m/s versus a 15 m/s best lap.
        let delta = profile.delta(elapsedInLap: 300 / 14, distanceInLap: 300)!
        XCTAssertEqual(delta, 300 / 14 - 300 / 15, accuracy: 0.1)
        XCTAssertEqual(LapFormat.state(delta), .behind)
        XCTAssertEqual(LapFormat.state(-delta), .ahead)
        XCTAssertNil(profile.delta(elapsedInLap: 10, distanceInLap: 5_000), "past the best lap's length")
    }

    func testLiveStatusUsesTheLapTimer() {
        let layout = TrackLayout(startFinish: startFinish)
        let points = loop(seconds: firstCrossing + period + 20)
        var timer = LapTimer(layout: layout)
        for p in points { _ = timer.feed(p) }
        let best = LapProfile.build(LapGeometry.slice(points, from: timer.laps[0].start, to: timer.laps[0].end))
        let status = TrackLiveStatus.make(timer: timer, best: best, bestLap: timer.laps[0].duration, at: points.last!.t)
        XCTAssertEqual(status.completedLaps, 1)
        XCTAssertEqual(status.lastLap ?? 0, period, accuracy: 0.1)
        XCTAssertEqual(status.delta ?? 99, 0, accuracy: 0.15, "same speed as the best lap: even")
        XCTAssertNotNil(status.lapStart)
    }

    func testSliceRebasesAndInterpolatesEnds() {
        let points = loop(seconds: 10)
        let slice = LapGeometry.slice(points, from: 2.5, to: 6.5)
        XCTAssertEqual(slice.first?.t, 0)
        XCTAssertEqual(slice.last?.t ?? 0, 4, accuracy: 1e-9)
        XCTAssertEqual(slice.count, 6)
        XCTAssertTrue(LapGeometry.slice(points, from: 5, to: 5).isEmpty)
    }

    // MARK: Formatting and speech

    func testFormatting() {
        XCTAssertEqual(LapFormat.time(62.44), "1:02.4")
        XCTAssertEqual(LapFormat.time(58.26), "58.3")
        XCTAssertEqual(LapFormat.time(59.96), "1:00.0")
        XCTAssertEqual(LapFormat.time(nil), "—")
        XCTAssertEqual(LapFormat.delta(0.84), "+0.8")
        XCTAssertEqual(LapFormat.delta(-1.25), "−1.3")
        XCTAssertEqual(LapFormat.delta(0.03), "0.0")
        let lap = Lap(number: 3, start: 0, end: 62.4, sectors: [], topSpeed: nil, distanceMeters: 0)
        XCTAssertEqual(LapFormat.lapAnnouncement(lap, previousBest: 61.6),
                       "Lap 3, 1 minute 2 point 4 seconds, 0 point 8 seconds slower than your best lap.")
        XCTAssertEqual(LapFormat.lapAnnouncement(lap, previousBest: 63),
                       "Lap 3, 1 minute 2 point 4 seconds, new best lap, 0 point 6 seconds faster than your best lap.")
        XCTAssertTrue(LapFormat.lapAnnouncement(lap, previousBest: nil).hasSuffix("your first timed lap."))
    }

    // MARK: Storage defaults

    func testMigrationDefaultsMeanNotATrack() {
        XCTAssertNil(TrackLayout.decode(nil), "a V5 route migrates with nil trackData: not a track")
        XCTAssertNil(TrackLayout.decode(Data()))
        XCTAssertNil(TrackLayout.decode(Data("garbage".utf8)))
        XCTAssertEqual(Lap.decode(nil), [], "a V5 drive migrates with nil lapData: no laps")
        let layout = TrackLayout(startFinish: startFinish, sectors: [sectorLine(.pi)])
        XCTAssertEqual(TrackLayout.decode(layout.encoded()), layout)
        let laps = [Lap(number: 1, start: 1, end: 50, sectors: [49], topSpeed: 20, distanceMeters: 600)]
        XCTAssertEqual(Lap.decode(Lap.encode(laps)), laps)
    }

    // MARK: Mode filtering

    private struct Run: ModeRun {
        var id = UUID()
        var duration: Double
        var ghostEligible = true
        var alternateGroupId: UUID? = nil
        var activityRaw: String? = nil
        var lapData: Data? = nil
        var record: DriveRecord {
            DriveRecord(id: id, departure: Date(timeIntervalSince1970: 1_700_000_000), duration: duration,
                        ghostEligible: ghostEligible)
        }
    }

    private func laps(_ durations: [Double]) -> Data {
        var start = 30.0
        return Lap.encode(durations.enumerated().map { i, d in
            defer { start += d }
            return Lap(number: i + 1, start: start, end: start + d, sectors: [d], topSpeed: nil, distanceMeters: 800)
        })
    }

    func testTrackLapsCompareOnlyWithinTrackMode() {
        let drive = Run(duration: 50)   // a 50 s drive on the same route is not a lap
        let walk = Run(duration: 45, activityRaw: "walk")
        let sessionA = Run(duration: 600, activityRaw: "track", lapData: laps([62, 60.5, 61]))
        let sessionB = Run(duration: 900, activityRaw: "track", lapData: laps([59.8, 63]))
        let skipped = Run(duration: 300, ghostEligible: false, activityRaw: "track", lapData: laps([40]))
        let runs = [drive, walk, sessionA, sessionB, skipped]

        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .track)?.id, sessionB.id, "the session with the best lap")
        XCTAssertEqual(ModeFiltering.bestTrackLap(runs)?.lap.duration, 59.8)
        XCTAssertEqual(ModeFiltering.records(runs, mode: .track).map { ($0.duration * 10).rounded() / 10 }.sorted(), [59.8, 60.5, 61, 62, 63])
        let stats = ModeFiltering.stats(runs, mode: .track)
        XCTAssertEqual(stats?.best, 59.8)
        XCTAssertEqual(stats?.bestID, sessionB.id)
        XCTAssertEqual(stats?.count, 5)
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .drive)?.id, drive.id, "track sessions never become a drive ghost")
        XCTAssertFalse(ModeFiltering.records(runs, mode: .drive).contains { $0.id == sessionA.id })
        XCTAssertNil(ModeFiltering.ghost([drive, walk], mode: .track))
    }

    func testTrackModeSettings() {
        XCTAssertEqual(ActivityMode.track.fixProfile, .track)
        XCTAssertEqual(FixFilter.MotionProfile.track.maxImpliedSpeed, 100)
        XCTAssertEqual(FixFilter.MotionProfile.track.maxAcceleration, 20)
        XCTAssertGreaterThan(FixFilter.MotionProfile.track.maxImpliedSpeed, FixFilter.MotionProfile.drive.maxImpliedSpeed)
        XCTAssertEqual(ActivityMode.track.kalmanProfile, .track)
        XCTAssertFalse(ActivityMode.track.allowsMarkers, "markers and police warnings are off on a track")
        XCTAssertFalse(ActivityMode.walk.allowsMarkers)
        XCTAssertTrue(ActivityMode.drive.allowsMarkers)
        XCTAssertFalse(ActivityMode.track.isOnFoot)
        XCTAssertEqual(ActivityMode.track.breadcrumbSpacing, 2)
        XCTAssertEqual(HistoryModeFilter.track.mode, .track)
    }
}

/// The LocationSource seam, with a scripted source standing in for an external receiver. XCTest runs tests on the
/// main thread; the body asserts that (a @MainActor test class cannot be discovered by Linux XCTest).
final class LocationSourceTests: XCTestCase {
    func testFakeSourceFeedsLapTimingOnlyWhileRunning() {
        MainActor.assumeIsolated { runFakeSourceScenario() }
    }

    @MainActor
    private func runFakeSourceScenario() {
        let center = GeoPoint(latitude: 40, longitude: -75)
        let layout = TrackLayout(startFinish: TrackLine.across(center: center, headingDegrees: 0))
        let source = ReplayLocationSource(name: "Fake 10 Hz", nominalRateHz: 10)
        let t0 = Date(timeIntervalSince1970: 2_000)
        let recorder = TrackFixRecorder(layout: layout, sessionStart: t0, source: source)
        func fix(_ north: Double, _ t: Double) -> LocationFix {
            let g = center.offset(east: 0, north: north)
            return LocationFix(latitude: g.latitude, longitude: g.longitude, timestamp: t0.addingTimeInterval(t),
                               horizontalAccuracy: 1, speed: 10)
        }
        XCTAssertFalse(source.emit([fix(-5, 0)]), "not started: nothing delivered")
        source.start()
        source.start()
        XCTAssertEqual(source.startCount, 1)
        XCTAssertTrue(source.emit([fix(-5, 0), fix(5, 1)]))
        // Drive a loop back to the south side, then cross again after 30 s.
        source.emit([fix(200, 10), fix(-200, 25), fix(-5, 30), fix(5, 31)])
        XCTAssertEqual(recorder.points.count, 6)
        XCTAssertEqual(recorder.timer.completedCount, 1)
        XCTAssertEqual(recorder.timer.laps.first?.duration ?? 0, 30, accuracy: 0.01)
        source.stop()
        XCTAssertFalse(source.isRunning)
        XCTAssertFalse(source.emit([fix(-5, 40)]))
        XCTAssertEqual(source.name, "Fake 10 Hz")
        XCTAssertEqual(source.nominalRateHz, 10)
        XCTAssertEqual(source.stopCount, 1)
    }
}
