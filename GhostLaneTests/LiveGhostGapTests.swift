import XCTest
@testable import GhostLane

final class LiveGhostGapTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testNoGhostReturnsEmptyOutput() throws {
        var gap = LiveGhostGap()
        let out = gap.update(elapsed: 30, distanceMeters: 400, now: t0)
        XCTAssertNil(out.delta)
        XCTAssertEqual(out.trend, .steady)
        XCTAssertNil(out.announcement)
        XCTAssertFalse(gap.hasGhost)
    }

    func testDistanceAlignmentMatchesGhostComparisonProfile() throws {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        XCTAssertTrue(gap.hasGhost)

        let out = gap.update(elapsed: ghostElapsed + 12, distanceMeters: mark, now: t0)
        XCTAssertEqual(out.delta ?? -1, 12, accuracy: 0.01)
        XCTAssertEqual(GhostDeltaStyle.state(out.delta ?? 0), .behind)
        XCTAssertNil(out.announcement, "the first published sample is not announced")
    }

    func testAheadWhenLiveIsFasterAtTheSameDistance() throws {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        let mark = profile.length * 0.4
        let ghostElapsed = profile.elapsed(atDistance: mark)

        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        let out = gap.update(elapsed: ghostElapsed - 9, distanceMeters: mark, now: t0)
        XCTAssertEqual(out.delta ?? 1, -9, accuracy: 0.01)
        XCTAssertEqual(GhostDeltaStyle.state(out.delta ?? 0), .ahead)
    }

    func testDeadBandShowsEvenNearZero() throws {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        let mark = profile.length / 3
        let ghostElapsed = profile.elapsed(atDistance: mark)

        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        let out = gap.update(elapsed: ghostElapsed + 0.3, distanceMeters: mark, now: t0)
        XCTAssertEqual(out.delta, 0)
        XCTAssertEqual(GhostDeltaStyle.state(out.delta ?? 1), .even)
    }

    func testOutputIsThrottledToAboutOneHertz() throws {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        let first = gap.update(elapsed: ghostElapsed + 4, distanceMeters: mark, now: t0)
        XCTAssertEqual(first.delta ?? -1, 4, accuracy: 0.01)

        let held = gap.update(elapsed: ghostElapsed + 20, distanceMeters: mark, now: t0.addingTimeInterval(0.4))
        XCTAssertEqual(held.delta, first.delta)
        XCTAssertNil(held.announcement)

        let next = gap.update(elapsed: ghostElapsed + 20, distanceMeters: mark, now: t0.addingTimeInterval(1.0))
        XCTAssertEqual(next.delta ?? -1, 20, accuracy: 0.01)
    }

    func testEMASmoothsASuddenJumpBeforeTheNextPublish() throws {
        var config = instantConfig
        config.emaAlpha = 0.4
        var gap = LiveGhostGap(config: config)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        let first = gap.update(elapsed: ghostElapsed, distanceMeters: mark, now: t0)
        XCTAssertEqual(first.delta ?? -1, 0, accuracy: 0.01)

        // Intermediate samples still update the EMA even though they are not published.
        _ = gap.update(elapsed: ghostElapsed + 20, distanceMeters: mark, now: t0.addingTimeInterval(0.5))
        let published = gap.update(elapsed: ghostElapsed + 20, distanceMeters: mark, now: t0.addingTimeInterval(1.0))
        // After one unpublished blend (8) and one more tick: 0.4*20 + 0.6*8 = 12.8
        XCTAssertEqual(published.delta ?? -1, 12.8, accuracy: 0.05)
    }

    func testTrendGainingWhenGapImprovesOverLookback() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        XCTAssertEqual(
            gap.update(elapsed: ghostElapsed + 15, distanceMeters: mark, now: t0).trend,
            .steady
        )
        let later = gap.update(elapsed: ghostElapsed + 4, distanceMeters: mark,
                               now: t0.addingTimeInterval(20))
        XCTAssertEqual(later.trend, .gaining)
    }

    func testTrendLosingWhenGapWorsensOverLookback() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        _ = gap.update(elapsed: ghostElapsed - 2, distanceMeters: mark, now: t0)
        let later = gap.update(elapsed: ghostElapsed + 8, distanceMeters: mark,
                               now: t0.addingTimeInterval(20))
        XCTAssertEqual(later.trend, .losing)
    }

    func testTrendHysteresisIgnoresSmallFlicker() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        _ = gap.update(elapsed: ghostElapsed + 10, distanceMeters: mark, now: t0)
        let flicker = gap.update(elapsed: ghostElapsed + 11, distanceMeters: mark,
                                 now: t0.addingTimeInterval(20))
        XCTAssertEqual(flicker.trend, .steady)
    }

    func testAnnouncementFiresOnAheadBehindSwitchAfterTheMinimumInterval() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        let first = gap.update(elapsed: ghostElapsed - 10, distanceMeters: mark, now: t0)
        XCTAssertNil(first.announcement)

        let tooSoon = gap.update(elapsed: ghostElapsed + 10, distanceMeters: mark,
                                 now: t0.addingTimeInterval(3))
        XCTAssertNil(tooSoon.announcement)

        let flipped = gap.update(elapsed: ghostElapsed + 10, distanceMeters: mark,
                                 now: t0.addingTimeInterval(8))
        XCTAssertEqual(GhostDeltaStyle.state(flipped.delta ?? 0), .behind)
        let spoken = try XCTUnwrap(flipped.announcement)
        XCTAssertTrue(spoken.contains("behind"), spoken)
        XCTAssertFalse(spoken.lowercased().contains("ahead"), spoken)
    }

    func testAnnouncementRequiresAMeaningfulChangeNotEveryTick() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(line(count: 11, secondsPerPoint: 10)))
        let mark = profile.length / 2
        let ghostElapsed = profile.elapsed(atDistance: mark)

        _ = gap.update(elapsed: ghostElapsed + 10, distanceMeters: mark, now: t0)
        let small = gap.update(elapsed: ghostElapsed + 12, distanceMeters: mark,
                               now: t0.addingTimeInterval(8))
        XCTAssertNil(small.announcement, "a 2 s drift is below the 5 s magnitude threshold")

        let big = gap.update(elapsed: ghostElapsed + 16, distanceMeters: mark,
                             now: t0.addingTimeInterval(16))
        let spoken = try XCTUnwrap(big.announcement)
        XCTAssertTrue(spoken.contains("behind"), spoken)
    }

    func testResetClearsTheGhostAndSmoothing() throws {
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: line(count: 11, secondsPerPoint: 10))
        XCTAssertTrue(gap.hasGhost)
        gap.reset()
        XCTAssertFalse(gap.hasGhost)
        let out = gap.update(elapsed: 40, distanceMeters: 200, now: t0)
        XCTAssertNil(out.delta)
    }

    // MARK: Dec 18 2026: matched by place on the ghost's path, so the finish agrees with the recap

    /// The ghost's GPS path zigzags 10 m either side of the road, so it measures about 2% longer than the live
    /// path over the same 10 km. Both drove the road at exactly 20 m/s, so the recap shows 0 s.
    private let origin = GeoPoint(latitude: 41.0, longitude: -81.7)

    private func wigglyGhost() -> [BreadcrumbPoint] {
        (0...100).map { i in
            let p = origin.offset(east: Double(i) * 100, north: i % 2 == 0 ? 10 : -10)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * 5, speed: 20)
        }
    }

    func testFinishGapMatchesTheRecapWhenTheGhostPathMeasuresLonger() throws {
        let ghost = wigglyGhost()
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        XCTAssertGreaterThan(profile.length, 10_150, "the ghost's path measures longer than the 10 km road")

        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        var last: LiveGhostGap.Output?
        for second in 0...500 {
            let t = Double(second)
            last = gap.update(elapsed: t, distanceMeters: 20 * t, position: origin.offset(east: 20 * t, north: 0),
                              now: t0.addingTimeInterval(t))
            if second == 250 {
                XCTAssertEqual(last?.delta ?? 99, 0, accuracy: 0.5, "halfway, side by side with the ghost")
            }
        }
        let recap = 500.0 - 500.0
        XCTAssertEqual(last?.delta ?? 99, recap, accuracy: 0.5, "the live gap at the finish agrees with the recap")

        // The old way, by distance driven, was about 10 s off at the finish.
        var byDistance = LiveGhostGap(config: instantConfig)
        byDistance.prepare(ghostPoints: ghost)
        let old = byDistance.update(elapsed: 500, distanceMeters: 10_000, now: t0)
        XCTAssertGreaterThan(old.delta ?? 0, 9)
    }

    func testAnOutAndBackRouteDoesNotMatchTheWayBackAtTheStart() throws {
        // Out 2 km east and back to the start: the start and the finish are the same place.
        let ghost = (0...40).map { i -> BreadcrumbPoint in
            let east = i <= 20 ? Double(i) * 100 : Double(40 - i) * 100
            let p = origin.offset(east: east, north: 0)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * 5, speed: 20)
        }
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        let out = gap.update(elapsed: 3, distanceMeters: 60, position: origin.offset(east: 60, north: 0), now: t0)
        XCTAssertEqual(out.delta ?? 99, 0, accuracy: 0.5, "matched on the way out, not on the way back")
    }

    func testOffTheGhostsRoadCarriesOnByDistanceFromTheLastMatch() throws {
        let ghost = wigglyGhost()
        var gap = LiveGhostGap(config: instantConfig)
        gap.prepare(ghostPoints: ghost)
        // Matched at 2 km (100 s into the ghost).
        _ = gap.update(elapsed: 100, distanceMeters: 2_000, position: origin.offset(east: 2_000, north: 0), now: t0)
        // A detour 500 m off the ghost's road, 400 m further on: no match, so 400 m past the last match.
        let detour = gap.update(elapsed: 120, distanceMeters: 2_400, position: origin.offset(east: 2_300, north: 500),
                                now: t0.addingTimeInterval(1))
        let profile = try XCTUnwrap(TrackDistanceProfile.build(ghost))
        let expectedMark = try XCTUnwrap(profile.nearestMark(to: origin.offset(east: 2_000, north: 0), from: 0,
                                                             to: 5_000, maxOffRoute: 100)) + 400
        XCTAssertEqual(detour.delta ?? 99, 120 - profile.elapsed(atDistance: expectedMark), accuracy: 0.01)
    }

    func testNearestMarkIgnoresAPositionFarFromThePath() throws {
        let profile = try XCTUnwrap(TrackDistanceProfile.build(wigglyGhost()))
        XCTAssertNil(profile.nearestMark(to: origin.offset(east: 3_000, north: 400), from: 0, to: 10_000,
                                         maxOffRoute: 100))
        let mark = try XCTUnwrap(profile.nearestMark(to: origin.offset(east: 3_000, north: 0), from: 0, to: 10_000,
                                                     maxOffRoute: 100))
        XCTAssertEqual(profile.elapsed(atDistance: mark), 150, accuracy: 0.3)
    }

    /// No smoothing, 1 Hz publish, 8 s announce interval — isolates announcement and trend tests.
    private var instantConfig: LiveGhostGap.Config {
        var config = LiveGhostGap.Config()
        config.outputInterval = 1
        config.emaAlpha = 1
        config.deadBand = 0.5
        config.trendLookback = 20
        config.trendMinLookback = 10
        config.trendHysteresis = 2
        config.announceInterval = 8
        config.announceMagnitude = 5
        return config
    }

    private func line(count: Int, secondsPerPoint: Double) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            BreadcrumbPoint(lat: 40 + Double(i) * 0.001, lon: -74, t: Double(i) * secondsPerPoint, speed: 15)
        }
    }
}
