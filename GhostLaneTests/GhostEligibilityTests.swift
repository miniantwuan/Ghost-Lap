import XCTest
@testable import GhostLane

final class GhostEligibilityTests: XCTestCase {

    // MARK: Scene presence

    func testInactiveBlipsStayCounted() {
        for duration in [1.0, 15.0, 45.0, 120.0, 400.0] {
            XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .inactive, duration: duration), .ignore,
                           "inactive for \(duration)s must not pause the run")
        }
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .active, duration: 60), .ignore)
        XCTAssertTrue(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: shortTrack(), arrivalOffset: 60)
        )
    }

    func testRealBackgroundTimeIsNotCounted() {
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 5), .ignore)
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 14.9), .ignore)
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 15), .pause)
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 60), .pause)
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 300), .pause)
        XCTAssertEqual(GhostEligibility.sceneVerdict(presence: .background, duration: 301), .end)

        let pause = DrivePause(start: 100, end: 160)
        XCTAssertFalse(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [pause], points: shortTrack(), arrivalOffset: 900)
        )
        // A pause that starts after arrival (lock at the destination) still does not exclude.
        let after = DrivePause(start: 950, end: 1020)
        XCTAssertTrue(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [after], points: shortTrack(), arrivalOffset: 900)
        )
    }

    func testHighwaySpeedFixGapDoesNotExclude() {
        // 40 s at about 70 mph is ~1,250 m — ordinary highway GPS spacing, not a hole.
        let a = BreadcrumbPoint(lat: 41.0, lon: -81.7, t: 600, speed: 31)
        let b = offset(from: a, metersNorth: 1_250, dt: 40, speed: 31)
        XCTAssertEqual(GhostEligibility.gpsGapVerdict(from: a, to: b), .ignore)
        XCTAssertFalse(GhostEligibility.hasPathBreakingGap([a, b]))
        XCTAssertTrue(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: [a, b], arrivalOffset: b.t)
        )

        // Two minutes at 65 mph is still continuous travel, well under the 5-minute path-break cap.
        let c = offset(from: b, metersNorth: 3_400, dt: 120, speed: 29)
        XCTAssertEqual(GhostEligibility.gpsGapVerdict(from: b, to: c), .ignore)
        XCTAssertTrue(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: [a, b, c], arrivalOffset: c.t)
        )
    }

    func testLongRealGPSGapExcludesTheRun() {
        // 6 minutes and 8 km: a hole in the path, even though the implied speed is a plausible 80 km/h.
        let a = BreadcrumbPoint(lat: 41.0, lon: -81.7, t: 200, speed: 25)
        let b = offset(from: a, metersNorth: 8_000, dt: 360, speed: 22)
        XCTAssertEqual(GhostEligibility.gpsGapVerdict(from: a, to: b), .pause)
        XCTAssertTrue(GhostEligibility.hasPathBreakingGap([a, b]))
        XCTAssertFalse(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: [a, b], arrivalOffset: b.t)
        )

        // The same 6 minutes at a rest stop (almost no movement) is not a broken path.
        let parked = offset(from: a, metersNorth: 8, dt: 360, speed: 0)
        XCTAssertEqual(GhostEligibility.gpsGapVerdict(from: a, to: parked), .ignore)
        XCTAssertTrue(
            GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: [a, parked], arrivalOffset: parked.t)
        )
    }

    // MARK: Override

    func testCountOverrideMakesAPausedRunEligible() {
        let pause = DrivePause(start: 100, end: 160)
        let points = shortTrack()
        XCTAssertFalse(
            GhostEligibility.isEligible(scenePauses: [pause], points: points, arrivalOffset: 900,
                                        override: .automatic)
        )
        XCTAssertTrue(
            GhostEligibility.isEligible(scenePauses: [pause], points: points, arrivalOffset: 900,
                                        override: .count)
        )
    }

    func testDoNotCountOverrideExcludesAnOtherwiseCleanRun() {
        let points = shortTrack()
        XCTAssertTrue(
            GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 900,
                                        override: .automatic)
        )
        XCTAssertFalse(
            GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 900,
                                        override: .doNotCount)
        )
    }

    func testCountOverrideOnASavedAnywayRunBecomesEligible() {
        let points = shortTrack()
        XCTAssertFalse(
            GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 900,
                                        override: .automatic, savedAnyway: true)
        )
        XCTAssertTrue(
            GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 900,
                                        override: .count, savedAnyway: true)
        )
    }

    func testOverrideRawRoundTrip() {
        XCTAssertEqual(CountOverride(nil), .automatic)
        XCTAssertEqual(CountOverride(true), .count)
        XCTAssertEqual(CountOverride(false), .doNotCount)
        XCTAssertNil(CountOverride.automatic.raw)
        XCTAssertEqual(CountOverride.count.raw, true)
        XCTAssertEqual(CountOverride.doNotCount.raw, false)
        XCTAssertTrue(CountOverride.count.eligible(automatic: false))
        XCTAssertFalse(CountOverride.doNotCount.eligible(automatic: true))
        XCTAssertTrue(CountOverride.automatic.eligible(automatic: true))
        XCTAssertFalse(CountOverride.automatic.eligible(automatic: false))
    }

    func testRestoreUsesOnlyPersistedBackgroundTime() {
        let backgrounded = Date(timeIntervalSince1970: 1_700_000_100)
        let staleFix = Date(timeIntervalSince1970: 1_700_000_050)   // 15+ s earlier than "now" would be
        XCTAssertEqual(GhostEligibility.restoreAwayStart(backgroundedAt: backgrounded, lastFixAt: staleFix),
                       backgrounded)
        XCTAssertNil(GhostEligibility.restoreAwayStart(backgroundedAt: nil, lastFixAt: staleFix),
                     "a stale GPS timestamp alone must not be treated as the app being away")
        XCTAssertNil(GhostEligibility.restoreAwayStart(backgroundedAt: nil, lastFixAt: nil))
    }

    // MARK: Helpers

    private func shortTrack() -> [BreadcrumbPoint] {
        let a = BreadcrumbPoint(lat: 41.0, lon: -81.7, t: 0, speed: 20)
        let b = offset(from: a, metersNorth: 400, dt: 20, speed: 20)
        return [a, b]
    }

    private func offset(from point: BreadcrumbPoint, metersNorth: Double, dt: Double, speed: Double) -> BreadcrumbPoint {
        // 1 degree of latitude is about 111,320 m.
        let lat = point.lat + metersNorth / 111_320.0
        return BreadcrumbPoint(lat: lat, lon: point.lon, t: point.t + dt, speed: speed)
    }
}
