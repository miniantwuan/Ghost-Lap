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
