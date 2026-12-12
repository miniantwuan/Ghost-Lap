import XCTest
@testable import GhostLane

final class DrivePolicyTests: XCTestCase {
    private let policy = DrivePolicy()
    // About 11.1 km north of the start (0.1 degree of latitude).
    private let route = RouteGeometry(start: GeoPoint(latitude: 40.0, longitude: -74.0),
                                      end: GeoPoint(latitude: 40.1, longitude: -74.0),
                                      radius: 250)

    /// Straight line of breadcrumbs from the start toward the end; `fraction` 1 = at the end.
    private func track(upTo fraction: Double, count: Int = 20, over seconds: Double = 1200) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            let f = fraction * Double(i) / Double(count - 1)
            return BreadcrumbPoint(lat: 40.0 + 0.1 * f, lon: -74.0, t: seconds * Double(i) / Double(count - 1))
        }
    }

    // MARK: Saving (blocker 2)

    func testRealDriveIsComplete() {
        XCTAssertEqual(policy.completion(duration: 1200, points: track(upTo: 1), route: route, typicalDuration: 1300), .complete)
    }

    func testSixtyOneSecondDriveThatNeverLeftStartIsRejected() {
        let still = [BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0), BreadcrumbPoint(lat: 40.0001, lon: -74.0, t: 61)]
        XCTAssertEqual(policy.completion(duration: 61, points: still, route: route, typicalDuration: nil),
                       .rejected(.didNotReachDestination))
    }

    func testStoppedHalfwayIsRejected() {
        XCTAssertEqual(policy.completion(duration: 700, points: track(upTo: 0.5), route: route, typicalDuration: 1300),
                       .rejected(.didNotReachDestination))
    }

    func testNoTrackIsRejected() {
        XCTAssertEqual(policy.completion(duration: 1200, points: [], route: route, typicalDuration: nil), .rejected(.noTrack))
        XCTAssertEqual(policy.completion(duration: 1200, points: [BreadcrumbPoint(lat: 40.1, lon: -74, t: 0)],
                                         route: route, typicalDuration: nil), .rejected(.noTrack))
    }

    func testJumpToDestinationWithTooLittleTrackIsRejected() {
        // Two points only: start-ish and end. The path covers the distance, so this is the "teleport" case caught by speed.
        let jump = [BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0), BreadcrumbPoint(lat: 40.1, lon: -74.0, t: 100)]
        XCTAssertEqual(policy.completion(duration: 100, points: jump, route: route, typicalDuration: nil),
                       .rejected(.impossiblyFast))
        // Track that ends at the destination but only covers a little of the route.
        let short = [BreadcrumbPoint(lat: 40.0985, lon: -74.0, t: 0), BreadcrumbPoint(lat: 40.1, lon: -74.0, t: 120)]
        XCTAssertEqual(policy.completion(duration: 120, points: short, route: route, typicalDuration: nil),
                       .rejected(.tooLittleDistance))
    }

    func testMuchShorterThanTypicalIsRejected() {
        // Reaches the end, plausible speed, but 5 minutes against a typical 30 (limit is 40%).
        XCTAssertEqual(policy.completion(duration: 300, points: track(upTo: 1, over: 300), route: route, typicalDuration: 1800),
                       .rejected(.tooShort))
        // 14 minutes (about 78% of typical) is fine.
        XCTAssertEqual(policy.completion(duration: 840, points: track(upTo: 1, over: 840), route: route, typicalDuration: 1800),
                       .complete)
    }

    func testStopNearDestinationWithinToleranceIsComplete() {
        var pts = track(upTo: 1)
        // End 300 m short of the destination: inside 1.5 x 250 m.
        pts[pts.count - 1] = BreadcrumbPoint(lat: 40.1 - 0.0027, lon: -74.0, t: 1200)
        XCTAssertEqual(policy.completion(duration: 1200, points: pts, route: route, typicalDuration: nil), .complete)
        // 600 m short: outside.
        pts[pts.count - 1] = BreadcrumbPoint(lat: 40.1 - 0.0054, lon: -74.0, t: 1200)
        XCTAssertEqual(policy.completion(duration: 1200, points: pts, route: route, typicalDuration: nil),
                       .rejected(.didNotReachDestination))
    }

    func testShortRouteCanBeSaved() {
        // Start and end 1 km apart, a 1 minute drive: no flat "60 s" rule gets in the way.
        let short = RouteGeometry(start: GeoPoint(latitude: 40.0, longitude: -74.0),
                                  end: GeoPoint(latitude: 40.009, longitude: -74.0), radius: 100)
        let pts = (0..<10).map { BreadcrumbPoint(lat: 40.0 + 0.009 * Double($0) / 9, lon: -74.0, t: Double($0) * 6) }
        XCTAssertEqual(policy.completion(duration: 54, points: pts, route: short, typicalDuration: nil), .complete)
    }

    func testTypicalDurationIsMedian() {
        XCTAssertNil(DrivePolicy.typicalDuration(of: []))
        XCTAssertEqual(DrivePolicy.typicalDuration(of: [100, 900, 300]), 300)
        XCTAssertEqual(DrivePolicy.typicalDuration(of: [100, 300, 500, 900]), 400)
        XCTAssertEqual(DrivePolicy.typicalDuration(of: [0, -5, 200]), 200)
    }

    // MARK: Running guard (blocker 1)

    private func verdict(elapsed: Double, auto: Bool = true, points: [BreadcrumbPoint] = [],
                         current: GeoPoint?, typical: Double? = 1200) -> DriveGuardVerdict {
        policy.runningVerdict(elapsed: elapsed, autoStarted: auto, route: route, points: points,
                              current: current, typicalDuration: typical)
    }

    func testReturningToStartCancelsAutoStart() {
        let nearStart = GeoPoint(latitude: 40.0005, longitude: -74.0)   // about 55 m from start
        XCTAssertEqual(verdict(elapsed: 300, current: nearStart), .cancel(.returnedToStart))
    }

    func testReturningToStartIsIgnoredRightAfterLeaving() {
        let nearStart = GeoPoint(latitude: 40.0005, longitude: -74.0)
        XCTAssertEqual(verdict(elapsed: 40, current: nearStart), .keep)
    }

    func testManualStartNearStartIsNotCancelledEarly() {
        let nearStart = GeoPoint(latitude: 40.0005, longitude: -74.0)
        XCTAssertEqual(verdict(elapsed: 900, auto: false, current: nearStart), .keep)
    }

    func testNormalProgressIsKept() {
        let pts = track(upTo: 0.4)
        XCTAssertEqual(verdict(elapsed: 700, points: pts, current: pts.last!.geo), .keep)
    }

    func testNeverProgressesCancelsAfterTimeout() {
        // Hangs about 400 m from the start (outside the circle, so no "returned"), for 12 minutes.
        let away = GeoPoint(latitude: 40.0036, longitude: -74.0)
        let pts = [BreadcrumbPoint(lat: 40.0036, lon: -74.0, t: 0)]
        XCTAssertEqual(verdict(elapsed: 540, points: pts, current: away), .keep)
        XCTAssertEqual(verdict(elapsed: 720, points: pts, current: away), .cancel(.noProgress))
    }

    func testOverduePastTypicalCancelsAnyDrive() {
        let pts = track(upTo: 0.4)
        // Typical 20 min: cap is max(50 min, 40 min) = 50 min.
        XCTAssertEqual(verdict(elapsed: 2900, auto: false, points: pts, current: pts.last!.geo), .keep)
        XCTAssertEqual(verdict(elapsed: 3100, auto: false, points: pts, current: pts.last!.geo), .cancel(.tooLong))
    }

    func testOverdueWithNoHistoryUsesDistanceBasedCap() {
        XCTAssertEqual(policy.maxDuration(route: route, typical: nil), 5400)      // 11 km / 5 m/s = 37 min, floor wins
        let far = RouteGeometry(start: route.start, end: GeoPoint(latitude: 41.0, longitude: -74.0), radius: 250)
        XCTAssertGreaterThan(policy.maxDuration(route: far, typical: nil), 5400)  // 111 km / 5 = 6.2 h
    }

    func testTwelveHourFalseStartIsCancelled() {
        XCTAssertEqual(verdict(elapsed: 12 * 3600, current: nil, typical: nil), .cancel(.tooLong))
    }

    func testOverlappingCirclesDoNotTriggerReturnRule() {
        let tight = RouteGeometry(start: route.start, end: GeoPoint(latitude: 40.002, longitude: -74.0), radius: 250)
        let v = policy.runningVerdict(elapsed: 300, autoStarted: true, route: tight, points: [],
                                      current: GeoPoint(latitude: 40.0005, longitude: -74.0), typicalDuration: 120)
        XCTAssertEqual(v, .keep)
    }

    // MARK: Background gap (design: tracking only while the app is open)

    func testPauseRules() {
        XCTAssertEqual(policy.pauseVerdict(away: 5), .ignore)
        XCTAssertEqual(policy.pauseVerdict(away: 14.9), .ignore)
        XCTAssertEqual(policy.pauseVerdict(away: 15), .pause)
        XCTAssertEqual(policy.pauseVerdict(away: 300), .pause)
        XCTAssertEqual(policy.pauseVerdict(away: 301), .end)
        XCTAssertFalse(policy.trackingGapExceeded(120))
        XCTAssertTrue(policy.trackingGapExceeded(400))
    }

    func testPausedRunIsNeverGhostEligible() {
        XCTAssertTrue(policy.isGhostEligible(pauses: []))
        XCTAssertFalse(policy.isGhostEligible(pauses: [DrivePause(start: 100, end: 160)]))
    }

    func testDistanceIsNotCreditedAcrossAPause() {
        // 5 points 1 km apart; the app was away between t=20 and t=40, covering the 2nd-3rd points.
        let pts = (0..<5).map { BreadcrumbPoint(lat: 40.0 + 0.009 * Double($0), lon: -74.0, t: Double($0) * 10) }
        let all = Breadcrumbs.length(of: pts)
        let withPause = Breadcrumbs.length(of: pts, excluding: [DrivePause(start: 20, end: 30)])
        XCTAssertEqual(all - withPause, pts[2].geo.distance(to: pts[3].geo), accuracy: 0.01)
        XCTAssertEqual(Breadcrumbs.length(of: pts, excluding: []), all, accuracy: 0.001)
    }

    func testInvalidSpeedIsNilNotZero() {
        XCTAssertNil(BreadcrumbPoint.validSpeed(-1))
        XCTAssertNil(BreadcrumbPoint.validSpeed(.nan))
        XCTAssertEqual(BreadcrumbPoint.validSpeed(0), 0)
        XCTAssertEqual(BreadcrumbPoint.validSpeed(13.4), 13.4)
        XCTAssertNil(BreadcrumbPoint(lat: 0, lon: 0, t: 0).speed)
    }

    func testPausedRunCannotBeBestOrGhost() {
        let fast = DriveRecord(departure: Date(), duration: 900, ghostEligible: false)
        let normal = DriveRecord(departure: Date(), duration: 1200)
        let stats = RouteStats(drives: [fast, normal])
        XCTAssertEqual(stats?.best, 1200)
        XCTAssertEqual(stats?.bestID, normal.id)
        // Paused runs are excluded from every number (H3): count, average, worst, best.
        XCTAssertEqual(stats?.count, 1)
        XCTAssertEqual(stats?.excludedCount, 1)
        // Only paused runs exist: no stats and no ghost, consistently (it used to fall back to the paused run).
        XCTAssertNil(RouteStats(drives: [fast]))
    }

    func testEveryReasonHasAMessage() {
        for r in [DriveCancelReason.returnedToStart, .noProgress, .tooLong, .trackingGap] { XCTAssertFalse(r.message(for: .drive).isEmpty) }
        for r in [DriveRejectReason.noTrack, .didNotReachDestination, .tooLittleDistance, .tooShort, .impossiblyFast] {
            XCTAssertFalse(r.message(for: .drive).isEmpty)
        }
    }
}

final class LocationAccessPolicyTests: XCTestCase {
    func testButtonActions() {
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.notDetermined), .requestWhenInUse)
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.denied), .openSettings)
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.restricted), .openSettings)
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.whenInUse), .nothing)
        XCTAssertEqual(LocationAccessPolicy.buttonTitle(.denied), "Open Settings")
        XCTAssertEqual(LocationAccessPolicy.buttonTitle(.notDetermined), "Allow location")
    }

    func testCanTrack() {
        XCTAssertTrue(LocationAccessPolicy.canTrack(.whenInUse))
        XCTAssertFalse(LocationAccessPolicy.canTrack(.denied))
        XCTAssertFalse(LocationAccessPolicy.canTrack(.notDetermined))
    }

    func testMessagesNeverAskForAlways() {
        for s in [LocationAuthState.notDetermined, .denied, .restricted] {
            XCTAssertFalse(LocationAccessPolicy.permissionMessage(s).contains("Always"))
        }
        XCTAssertFalse(LocationAccessPolicy.openAppNote.contains("Always"))
    }

    func testLocationErrorCodes() {
        XCTAssertNil(LocationAccessPolicy.message(forLocationErrorCode: 0))   // locationUnknown
        XCTAssertNotNil(LocationAccessPolicy.message(forLocationErrorCode: 1))  // denied
        XCTAssertNotNil(LocationAccessPolicy.message(forLocationErrorCode: 2))
    }

    func testMonitoringFailureMentionsLimit() {
        let text = LocationAccessPolicy.message(forMonitoringFailureCode: 5, regionID: "gl-start-x")
        XCTAssertTrue(text.contains("20"))
    }

    func testGeofenceBudget() {
        XCTAssertEqual(GeofenceBudget.plan(autoDetectRoutes: 0), GeofenceBudget.Plan(monitored: 0, skipped: 0))
        XCTAssertEqual(GeofenceBudget.plan(autoDetectRoutes: 10), GeofenceBudget.Plan(monitored: 10, skipped: 0))
        XCTAssertEqual(GeofenceBudget.plan(autoDetectRoutes: 12), GeofenceBudget.Plan(monitored: 10, skipped: 2))
        XCTAssertNil(GeofenceBudget.message(for: GeofenceBudget.plan(autoDetectRoutes: 10)))
        XCTAssertNotNil(GeofenceBudget.message(for: GeofenceBudget.plan(autoDetectRoutes: 11)))
        XCTAssertEqual(GeofenceBudget.plan(autoDetectRoutes: 5, limit: 4), GeofenceBudget.Plan(monitored: 2, skipped: 3))
    }
}

final class StartDetectorTests: XCTestCase {
    private let id = UUID()
    private let route = RouteGeometry(start: GeoPoint(latitude: 40.0, longitude: -74.0),
                                      end: GeoPoint(latitude: 40.1, longitude: -74.0), radius: 250)
    private func at(meters north: Double) -> GeoPoint { GeoPoint(latitude: 40.0 + north / 111_195, longitude: -74.0) }

    func testLeavingTheStartCircleStartsOnce() {
        var d = StartDetector()
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 50)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 240)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 265)))   // inside hysteresis band
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 300)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 500)))   // only once
    }

    func testOpeningTheAppOutsideNeverStarts() {
        var d = StartDetector()
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 800)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 1200)))
    }

    func testReenteringAndLeavingAgainStartsAgain() {
        var d = StartDetector()
        _ = d.update(routeID: id, route: route, position: at(meters: 10))
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 400)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 100)))
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 400)))
    }

    func testResetForgetsInside() {
        var d = StartDetector()
        _ = d.update(routeID: id, route: route, position: at(meters: 10))
        d.reset()
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 400)))
    }

    func testArming() {
        let d = StartDetector()
        XCTAssertFalse(d.isArmed(routes: [], position: nil))
        XCTAssertTrue(d.isArmed(routes: [route], position: nil))
        XCTAssertTrue(d.isArmed(routes: [route], position: at(meters: 2000)))
        XCTAssertFalse(d.isArmed(routes: [route], position: at(meters: 5000)))
    }

    func testPoorAccuracyFixDoesNotStartADrive() {
        var d = StartDetector()
        let now = Date()
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 10), now: now, accuracy: 20))
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 300), now: now, accuracy: 90),
                       "a 90 m fix must not fire auto-start (F3 / F4)")
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 300), now: now, accuracy: 25))
    }

    func testAutoStopRequiresRearmAndCooldownBeforeTheNextStart() {
        var d = StartDetector()
        let t0 = Date()
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 10), now: t0, accuracy: 20))
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 300), now: t0, accuracy: 20))
        d.noteAutoStop(at: t0)
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0))
        // Still parked at a reverse-route start: a 90 m jump must not start a new drive.
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 200), now: t0, accuracy: 20),
                       "inside after auto-stop re-arms, does not start")
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 300), now: t0.addingTimeInterval(10),
                                accuracy: 20),
                       "cooldown has not elapsed")
        let later = t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)
        XCTAssertTrue(d.allowsAutoStart(routeID: id, at: later), "re-armed and cooled down")
        // After the failed mid-cooldown exit, inside was cleared: must see inside again, then leave.
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 200), now: later, accuracy: 20))
        XCTAssertTrue(d.update(routeID: id, route: route, position: at(meters: 300), now: later, accuracy: 20))
    }

    func testRegionEntryRearmsWithoutAGoodFix() {
        var d = StartDetector()
        let t0 = Date()
        d.noteAutoStop(at: t0)
        // 45–60 m inside fixes still do not re-arm via update() (Recheck F6 test).
        XCTAssertFalse(d.update(routeID: id, route: route, position: at(meters: 10), now: t0.addingTimeInterval(200),
                                accuracy: 45))
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(200)))
        d.noteRegionEntry(routeID: id)
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(100)), "still cooling down")
        XCTAssertTrue(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)))
    }

    func testRegionExitAfterCooldownStartsWithoutRearm() {
        var d = StartDetector()
        let t0 = Date()
        d.noteAutoStop(at: t0)
        XCTAssertFalse(d.allowsRegionExitStart(routeID: id, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)),
                       "GPS backup still needs a re-arm")
        XCTAssertTrue(d.allowsRegionExitStart(routeID: id, at: t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)))
    }

    func testConfirmedOutsideGatesTheHalfMileStart() {
        let d = StartDetector()
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: at(meters: 200), accuracy: 5),
                       "still inside r+25")
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: at(meters: 274), accuracy: 5))
        XCTAssertTrue(d.isConfirmedOutside(route: route, position: at(meters: 276), accuracy: 5))
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: at(meters: 400), accuracy: 31),
                       "a poor fix neither confirms nor vetoes")
        XCTAssertTrue(d.isConfirmedOutside(route: route, position: at(meters: 400), accuracy: 30))
    }

    /// Replaces the old 20 s "start anyway" garage fallback (TestFlight false start at home): a region
    /// exit with no good fix never starts; only two fresh ≤30 m fixes beyond r+75 do.
    func testRegionExitNeverStartsOnTimeoutOnlyOnConfirmingFixes() {
        var d = StartDetector()
        let t0 = Date(timeIntervalSince1970: 4_000_000)
        d.noteLaunch(at: t0)
        d.noteRegionExit(routeID: id, at: t0)
        // Poor GPS, then nothing, for longer than the old 20 s timeout: no start.
        XCTAssertFalse(d.observe(routeID: id, route: route, position: at(meters: 400), accuracy: 50,
                                 timestamp: t0.addingTimeInterval(5), now: t0.addingTimeInterval(5)))
        XCTAssertFalse(d.observe(routeID: id, route: route, position: at(meters: 10), accuracy: 65,
                                 timestamp: t0.addingTimeInterval(25), now: t0.addingTimeInterval(25)))
        // Good fixes beyond r+25 but not r+75 do not start.
        XCTAssertFalse(d.observe(routeID: id, route: route, position: at(meters: 300), accuracy: 10,
                                 timestamp: t0.addingTimeInterval(30), now: t0.addingTimeInterval(30)))
        XCTAssertFalse(d.observe(routeID: id, route: route, position: at(meters: 320), accuracy: 10,
                                 timestamp: t0.addingTimeInterval(31), now: t0.addingTimeInterval(31)))
        // Two consecutive good fixes beyond r+75 (garage: first good fixes already well outside).
        XCTAssertFalse(d.observe(routeID: id, route: route, position: at(meters: 340), accuracy: 10,
                                 timestamp: t0.addingTimeInterval(33), now: t0.addingTimeInterval(33)))
        XCTAssertTrue(d.observe(routeID: id, route: route, position: at(meters: 360), accuracy: 10,
                                timestamp: t0.addingTimeInterval(34), now: t0.addingTimeInterval(34)))
    }
}

final class ReportPolicyTests: XCTestCase {
    private let policy = ReportPolicy()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let here = GeoPoint(latitude: 40.0, longitude: -74.0)

    func testFreshFixIsAccepted() {
        XCTAssertEqual(policy.decide(now: now, fix: (here, now.addingTimeInterval(-3)), lastReport: nil), .accept)
    }

    func testNoFixAndStaleFixAreRefused() {
        XCTAssertEqual(policy.decide(now: now, fix: nil, lastReport: nil), .noFix)
        XCTAssertEqual(policy.decide(now: now, fix: (here, now.addingTimeInterval(-16)), lastReport: nil), .staleFix)
        XCTAssertEqual(policy.decide(now: now, fix: (here, now.addingTimeInterval(-15)), lastReport: nil), .accept)
    }

    func testDoubleTapIsIgnored() {
        let last = (point: here, time: now.addingTimeInterval(-4))
        XCTAssertEqual(policy.decide(now: now, fix: (here, now), lastReport: last), .duplicate)
        // After 10 s it is a new report.
        let older = (point: here, time: now.addingTimeInterval(-10))
        XCTAssertEqual(policy.decide(now: now, fix: (here, now), lastReport: older), .accept)
    }

    func testQuickReportAtAnotherSpotIsAccepted() {
        let last = (point: here, time: now.addingTimeInterval(-4))
        let far = GeoPoint(latitude: 40.01, longitude: -74.0)   // about 1.1 km away
        XCTAssertEqual(policy.decide(now: now, fix: (far, now), lastReport: last), .accept)
    }

    func testMessages() {
        XCTAssertNil(ReportPolicy.Decision.accept.message)
        XCTAssertNotNil(ReportPolicy.Decision.duplicate.message)
        XCTAssertLessThan(WarningCue.spokenText.count, 60)
    }
}

/// Sessions with no destination end on their own after a long time parked, saved up to when they stopped.
final class SessionIdleTimeoutTests: XCTestCase {
    private let parked = GeoPoint(latitude: 40.0, longitude: -75.0)

    private func point(_ meters: Double, north of: GeoPoint, t: Double) -> BreadcrumbPoint {
        let lat = of.latitude + meters / 111_320
        return BreadcrumbPoint(lat: lat, lon: of.longitude, t: t)
    }

    func testStillSinceIsTheFirstPointOfTheFinalParkedStretch() {
        let points = [point(500, north: parked, t: 0), point(200, north: parked, t: 60),
                      point(10, north: parked, t: 120), point(0, north: parked, t: 180), point(5, north: parked, t: 900)]
        XCTAssertEqual(SessionIdleTimeout.stillSinceOffset(points: points), 120)
        XCTAssertNil(SessionIdleTimeout.stillSinceOffset(points: []))
    }

    func testEndsOnlyAfterThirtyMinutesWithoutMoving() {
        let points = [point(500, north: parked, t: 0), point(0, north: parked, t: 100)]
        XCTAssertFalse(SessionIdleTimeout.shouldEnd(points: points, nowOffset: 100 + 29 * 60))
        XCTAssertTrue(SessionIdleTimeout.shouldEnd(points: points, nowOffset: 100 + 30 * 60))
    }

    func testMovingAgainRestartsTheClock() {
        let points = [point(0, north: parked, t: 0), point(0, north: parked, t: 1000), point(400, north: parked, t: 1500)]
        XCTAssertFalse(SessionIdleTimeout.shouldEnd(points: points, nowOffset: 1500 + 20 * 60))
    }

    func testOnlySessionsWithoutADestinationKeepWhatTheyRecordedThroughAGap() {
        XCTAssertTrue(SessionIdleTimeout.savesUpToGap(isFreeDrive: true, isTrack: false, isWalkLap: false))
        XCTAssertTrue(SessionIdleTimeout.savesUpToGap(isFreeDrive: false, isTrack: true, isWalkLap: false))
        XCTAssertTrue(SessionIdleTimeout.savesUpToGap(isFreeDrive: false, isTrack: false, isWalkLap: true))
        XCTAssertFalse(SessionIdleTimeout.savesUpToGap(isFreeDrive: false, isTrack: false, isWalkLap: false))
    }

    func testAKeptBackupRemembersWhenTheUnsavedSessionArrived() throws {
        var state = ActiveDriveState(routeID: UUID(), routeName: "Loop", startedAt: Date(timeIntervalSince1970: 1_000),
                                     autoStarted: false)
        state.unsavedArrival = Date(timeIntervalSince1970: 2_000)
        let decoded = try JSONDecoder().decode(ActiveDriveState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.unsavedArrival, Date(timeIntervalSince1970: 2_000))

        let old = #"{"routeID":"\#(UUID().uuidString)","routeName":"Old","startedAt":0,"autoStarted":false}"#
        XCTAssertNil(try JSONDecoder().decode(ActiveDriveState.self, from: Data(old.utf8)).unsavedArrival)
    }
}

