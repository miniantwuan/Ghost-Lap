import XCTest
@testable import GhostLane

/// Tests for the re-check fixes (docs/recheck-group-a.md): B1, B2, H1-H3, AS1, T1-T9.
final class ReCheckFixesTests: XCTestCase {
    private let policy = DrivePolicy()
    private let a = GeoPoint(latitude: 40.0, longitude: -74.0)
    private let b = GeoPoint(latitude: 40.1, longitude: -74.0)      // about 11.1 km north of A
    private var route: RouteGeometry { RouteGeometry(start: a, end: b, radius: 250) }
    private let id = UUID()

    private func north(_ meters: Double, of p: GeoPoint? = nil) -> GeoPoint {
        let base = p ?? a
        return GeoPoint(latitude: base.latitude + meters / 111_195, longitude: base.longitude)
    }

    private func line(from: GeoPoint, to: GeoPoint, count: Int, over seconds: Double) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            let f = Double(i) / Double(count - 1)
            return BreadcrumbPoint(lat: from.latitude + (to.latitude - from.latitude) * f,
                                   lon: from.longitude, t: seconds * f)
        }
    }

    // MARK: B1 / T1: no phantom auto-start at the destination

    func testFirstFixAtDestinationAfterManualDriveDoesNotAutoStart() {
        var d = StartDetector()
        XCTAssertFalse(d.update(routeID: id, route: route, position: a))      // parked at A (inside)
        d.markStarted(routeID: id)                                           // drive began by button / geofence exit
        // No fixes were fed during the drive. The drive ends at B and the first fix there arrives:
        XCTAssertFalse(d.update(routeID: id, route: route, position: b))
        XCTAssertFalse(d.update(routeID: id, route: route, position: north(30, of: b)))
    }

    func testFeedingFixesDuringTheDriveAlsoPreventsPhantomStart() {
        var d = StartDetector()
        XCTAssertFalse(d.update(routeID: id, route: route, position: a))
        // Drive started externally (detector not told), but fixes keep being fed while it runs.
        // The first fix outside the circle is "just left"; the coordinator ignores it because a drive is active...
        XCTAssertTrue(d.update(routeID: id, route: route, position: north(400)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: north(5_000)))
        // ...and at B nothing fires.
        XCTAssertFalse(d.update(routeID: id, route: route, position: b))
    }

    func testBackToBackTripsStillAutoStartTheReturn() {
        let back = RouteGeometry(start: b, end: a, radius: 250)
        let backID = UUID()
        var d = StartDetector()
        XCTAssertFalse(d.update(routeID: id, route: route, position: a))
        d.markStarted(routeID: id)
        // Arrive at B: A->B detector stays quiet, B->A sees the car inside its start circle.
        XCTAssertFalse(d.update(routeID: id, route: route, position: b))
        XCTAssertFalse(d.update(routeID: backID, route: back, position: b))
        // Leaving B starts the return trip, exactly once.
        XCTAssertTrue(d.update(routeID: backID, route: back, position: north(-400, of: b)))
        XCTAssertFalse(d.update(routeID: id, route: route, position: north(-400, of: b)))
        // Later, back at A: no phantom start of A->B from the first fix there.
        XCTAssertFalse(d.update(routeID: id, route: route, position: a))
    }

    // MARK: B2 / T2: report fix age for a parked phone

    func testStationaryPhoneMayReportWithAnOlderFix() {
        let p = ReportPolicy()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old90 = (point: a, time: now.addingTimeInterval(-90))
        XCTAssertEqual(p.decide(now: now, fix: old90, speed: 0, lastReport: nil), .accept)
        XCTAssertEqual(p.decide(now: now, fix: old90, speed: 0.4, lastReport: nil), .accept)
        // Moving, or unknown speed: an old fix is not good enough.
        XCTAssertEqual(p.decide(now: now, fix: old90, speed: 12, lastReport: nil), .staleFix)
        XCTAssertEqual(p.decide(now: now, fix: old90, speed: nil, lastReport: nil), .staleFix)
        // Even stationary, older than 2 minutes asks for a fresh fix.
        let old121 = (point: a, time: now.addingTimeInterval(-121))
        XCTAssertEqual(p.decide(now: now, fix: old121, speed: 0, lastReport: nil), .staleFix)
        XCTAssertTrue(ReportPolicy.Decision.staleFix.needsFreshFix)
        XCTAssertTrue(ReportPolicy.Decision.noFix.needsFreshFix)
        XCTAssertFalse(ReportPolicy.Decision.duplicate.needsFreshFix)
        XCTAssertFalse(ReportPolicy.Decision.accept.needsFreshFix)
    }

    func testStationaryOldFixStillObeysDebounce() {
        let p = ReportPolicy()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let last = (point: a, time: now.addingTimeInterval(-4))
        XCTAssertEqual(p.decide(now: now, fix: (a, now.addingTimeInterval(-90)), speed: 0, lastReport: last), .duplicate)
    }

    // MARK: H1 / T3: overdue drives that are legitimate are not deleted

    func testOverdueDriveStillMovingTowardDestinationIsKept() {
        // Typical 30 min: cap is 75 min. At 80 min the car is still moving (a breadcrumb 60 s ago): keep.
        let pts = line(from: a, to: north(8_000), count: 40, over: 4_740)
        let v = policy.runningVerdict(elapsed: 4_800, autoStarted: false, route: route, points: pts,
                                      current: north(8_000), typicalDuration: 1_800)
        XCTAssertEqual(v, .keep)
    }

    func testOverdueStalledDriveAwayFromDestinationIsCancelled() {
        let pts = line(from: a, to: north(8_000), count: 40, over: 2_000)    // last breadcrumb at 2000 s
        let v = policy.runningVerdict(elapsed: 4_800, autoStarted: false, route: route, points: pts,
                                      current: north(8_000), typicalDuration: 1_800)
        XCTAssertEqual(v, .cancel(.tooLong))
    }

    func testOverdueButMovingForeverHitsTheHardCap() {
        let pts = line(from: a, to: north(8_000), count: 40, over: 15_000)
        let v = policy.runningVerdict(elapsed: 15_100, autoStarted: false, route: route, points: pts,
                                      current: north(8_000), typicalDuration: 1_800)   // cap 4500, hard cap 14400
        XCTAssertEqual(v, .cancel(.tooLong))
    }

    func testOverdueAtTheDestinationIsFinishedNotDeleted() {
        let pts = line(from: a, to: b, count: 40, over: 1_500)
        let v = policy.runningVerdict(elapsed: 6_000, autoStarted: false, route: route, points: pts,
                                      current: b, typicalDuration: 1_800)
        XCTAssertEqual(v, .finishAtDestination)
        // And finishing it saves it.
        XCTAssertEqual(policy.completion(duration: 1_500, points: pts, route: route, typicalDuration: 1_800), .complete)
    }

    // MARK: T5: short routes finish without a fixed 3 minute rule

    func testShortRouteFinishesOnArrivalAfter150Seconds() {
        let shortRoute = RouteGeometry(start: a, end: north(600), radius: 100)
        let pts = line(from: a, to: north(600), count: 10, over: 150)
        XCTAssertTrue(policy.hasArrived(elapsed: 150, points: pts, current: north(600), route: shortRoute, typicalDuration: 150))
        // Not there yet: not arrived.
        XCTAssertFalse(policy.hasArrived(elapsed: 100, points: Array(pts.prefix(6)), current: north(330), route: shortRoute, typicalDuration: 150))
    }

    func testEarlyPassOfALongRouteDoesNotFinishIt() {
        // 60 s in, a stray fix lands in the end circle but the track covers almost nothing of the route.
        let pts = [BreadcrumbPoint(lat: a.latitude, lon: a.longitude, t: 0)]
        XCTAssertFalse(policy.hasArrived(elapsed: 60, points: pts, current: b, route: route, typicalDuration: 1_200))
    }

    func testArrivalDoesNotNeedAFixAfterTheFirstOneInTheCircle() {
        // Parked car: the arrival fix is the last one. hasArrived is true from that fix on, so the guard timer can finish it.
        let pts = line(from: a, to: b, count: 30, over: 1_100)
        XCTAssertTrue(policy.hasArrived(elapsed: 1_100, points: pts, current: b, route: route, typicalDuration: 1_200))
        XCTAssertTrue(policy.hasArrived(elapsed: 1_100, points: pts, current: b, route: route, typicalDuration: nil))
    }

    func testHasArrivedUsesATightZoneNotTheSaveTolerance() {
        // F3: a 45 s stop anywhere inside 1.5× radius (375 m at r=250, 900 m at r=600)
        // must not end the run. Auto-stop uses min(radius, 150 m); endTolerance stays the
        // save-match radius.
        let pts = line(from: a, to: b, count: 30, over: 1_100)
        XCTAssertEqual(policy.arrivalRadius(route: route), 150, accuracy: 0.001)
        XCTAssertEqual(policy.endTolerance(route: route), 375, accuracy: 0.001)
        XCTAssertTrue(policy.hasArrived(elapsed: 1_100, points: pts, current: b,
                                        route: route, typicalDuration: 1_200))
        XCTAssertTrue(policy.hasArrived(elapsed: 1_100, points: pts, current: north(100, of: b),
                                        route: route, typicalDuration: 1_200))
        let inSaveButNotArrival = north(200, of: b)
        XCTAssertLessThanOrEqual(b.distance(to: inSaveButNotArrival), policy.endTolerance(route: route))
        XCTAssertGreaterThan(b.distance(to: inSaveButNotArrival), policy.arrivalRadius(route: route))
        XCTAssertFalse(policy.hasArrived(elapsed: 1_100, points: pts, current: inSaveButNotArrival,
                                         route: route, typicalDuration: 1_200))
        let wide = RouteGeometry(start: a, end: b, radius: 600)
        XCTAssertEqual(policy.arrivalRadius(route: wide), 150, accuracy: 0.001)
        XCTAssertEqual(policy.endTolerance(route: wide), 900, accuracy: 0.001)
        XCTAssertFalse(policy.hasArrived(elapsed: 1_100, points: pts, current: north(300, of: b),
                                         route: wide, typicalDuration: 1_200))
        XCTAssertFalse(policy.hasArrived(elapsed: 1_100, points: pts, current: b, route: route,
                                         typicalDuration: 1_200, accuracy: 80),
                       "fixes worse than 30 m do not decide auto-stop")
        XCTAssertTrue(policy.hasArrived(elapsed: 1_100, points: pts, current: b, route: route,
                                        typicalDuration: 1_200, accuracy: 25))
    }

    // MARK: H2 / T4: loop routes

    func testLoopRouteStationaryDriveIsRejected() {
        let loop = RouteGeometry(start: a, end: a, radius: 150)
        let still = [BreadcrumbPoint(lat: a.latitude, lon: a.longitude, t: 0),
                     BreadcrumbPoint(lat: a.latitude + 0.00001, lon: a.longitude, t: 25)]
        XCTAssertEqual(policy.completion(duration: 25, points: still, route: loop, typicalDuration: nil), .rejected(.tooLittleDistance))
        let still2 = [BreadcrumbPoint(lat: a.latitude, lon: a.longitude, t: 0),
                      BreadcrumbPoint(lat: a.latitude, lon: a.longitude, t: 600)]
        XCTAssertEqual(policy.completion(duration: 600, points: still2, route: loop, typicalDuration: nil), .rejected(.tooLittleDistance))
        XCTAssertFalse(policy.hasArrived(elapsed: 600, points: still2, current: a, route: loop, typicalDuration: nil))
    }

    func testRealLoopIsAccepted() {
        let loop = RouteGeometry(start: a, end: a, radius: 150)
        let out = line(from: a, to: north(1_000), count: 15, over: 300)
        let back = line(from: north(1_000), to: a, count: 15, over: 300).map {
            BreadcrumbPoint(lat: $0.lat, lon: $0.lon, t: $0.t + 300)
        }
        let pts = out + back
        XCTAssertEqual(policy.completion(duration: 600, points: pts, route: loop, typicalDuration: nil), .complete)
        XCTAssertTrue(policy.hasArrived(elapsed: 600, points: pts, current: a, route: loop, typicalDuration: 600))
    }

    func testLoopThatNeverReallyMovedFailsEvenWithLongPath() {
        // GPS jitter inside the circle adds path, but never gets out of the circle and never moves at 1 m/s.
        let loop = RouteGeometry(start: a, end: a, radius: 150)
        var pts: [BreadcrumbPoint] = []
        for i in 0..<30 {
            pts.append(BreadcrumbPoint(lat: a.latitude + (i % 2 == 0 ? 0.0006 : -0.0006), lon: a.longitude, t: Double(i) * 100))
        }
        XCTAssertEqual(policy.completion(duration: 2_900, points: pts, route: loop, typicalDuration: nil), .rejected(.tooLittleDistance))
    }

    // MARK: H3 / T6: one filter for paused runs

    func testPausedRunsAreExcludedFromAllStatsAndPredictions() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let normal = (0..<4).map { DriveRecord(departure: day.addingTimeInterval(Double($0) * 86_400), duration: 1_200) }
        let paused = DriveRecord(departure: day, duration: 3_000, ghostEligible: false)
        let stats = RouteStats(drives: normal + [paused])
        XCTAssertEqual(stats?.count, 4)
        XCTAssertEqual(stats?.excludedCount, 1)
        XCTAssertEqual(stats?.average, 1_200)
        XCTAssertEqual(stats?.worst, 1_200)
        XCTAssertEqual(DriveRecord.countable(normal + [paused]).count, 4)
        // Prediction ignores the 3000 s paused run.
        let withPaused = PredictionEngine(drives: normal + [paused], calendar: .current)
        let without = PredictionEngine(drives: normal, calendar: .current)
        XCTAssertEqual(withPaused.predictDuration(departingAt: day), without.predictDuration(departingAt: day))
        // Best and ghost agree: with only paused runs there is neither.
        XCTAssertNil(RouteStats(drives: [paused]))
    }

    // MARK: T7: live distance equals saved distance across a pause

    func testLiveDistanceMatchesSavedDistanceAcrossAPause() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var state = ActiveDriveState(routeID: id, routeName: "A to B", startedAt: start, autoStarted: false)
        XCTAssertTrue(state.appendFix(latitude: a.latitude, longitude: a.longitude, rawSpeed: 10, at: start))
        let p1 = north(500)
        XCTAssertTrue(state.appendFix(latitude: p1.latitude, longitude: p1.longitude, rawSpeed: 10, at: start.addingTimeInterval(100)))
        // The app is away from t=150 to t=400; the car drives 3 km meanwhile.
        state.pauses.append(DrivePause(start: 150, end: 400))
        let p2 = north(3_500)
        XCTAssertTrue(state.appendFix(latitude: p2.latitude, longitude: p2.longitude, rawSpeed: 10, at: start.addingTimeInterval(450)))
        let p3 = north(4_000)
        XCTAssertTrue(state.appendFix(latitude: p3.latitude, longitude: p3.longitude, rawSpeed: -1, at: start.addingTimeInterval(500)))
        // Too close to the last point: skipped.
        XCTAssertFalse(state.appendFix(latitude: p3.latitude, longitude: p3.longitude, rawSpeed: 0, at: start.addingTimeInterval(510)))
        let saved = Breadcrumbs.length(of: state.points, excluding: state.pauses)
        XCTAssertEqual(state.distanceMeters, saved, accuracy: 0.5)
        XCTAssertEqual(state.distanceMeters, 1_000, accuracy: 5)     // 500 before + 500 after, nothing for the 3 km gap
        XCTAssertNil(state.points.last?.speed)                        // -1 stored as unknown, not 0
    }

    // MARK: T8: older snapshots still decode

    func testSnapshotWithoutPausesStillDecodes() throws {
        let json = """
        {"routeID":"\(id.uuidString)","routeName":"Old","startedAt":0,"autoStarted":true,
         "points":[{"lat":40,"lon":-74,"t":0}],"distanceMeters":12.5}
        """
        let state = try JSONDecoder().decode(ActiveDriveState.self, from: Data(json.utf8))
        XCTAssertEqual(state.pauses, [])
        XCTAssertNil(state.lastFixAt)
        XCTAssertNil(state.backgroundedAt)
        XCTAssertFalse(state.waitingForStart)
        XCTAssertEqual(state.points.count, 1)
        XCTAssertEqual(state.distanceMeters, 12.5)
        // And a full round trip keeps everything.
        var full = state
        full.pauses = [DrivePause(start: 10, end: 40)]
        full.lastFixAt = Date(timeIntervalSince1970: 100)
        let back = try JSONDecoder().decode(ActiveDriveState.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(back, full)
    }

    // MARK: AS1: screen awake timeout

    func testScreenSleepsAfterNoMovementWhileArmed() {
        let s = ScreenAwakePolicy()
        XCTAssertTrue(s.shouldKeepAwake(driveActive: false, armed: true, secondsSinceMovement: 60))
        XCTAssertTrue(s.shouldKeepAwake(driveActive: false, armed: true, secondsSinceMovement: 719))
        XCTAssertFalse(s.shouldKeepAwake(driveActive: false, armed: true, secondsSinceMovement: 720))
        XCTAssertFalse(s.shouldKeepAwake(driveActive: false, armed: false, secondsSinceMovement: 0))
        // A drive in progress always keeps it on.
        XCTAssertTrue(s.shouldKeepAwake(driveActive: true, armed: false, secondsSinceMovement: 99_999))
        XCTAssertEqual(s.secondsUntilSleep(secondsSinceMovement: 200), 520)
        XCTAssertEqual(s.secondsUntilSleep(secondsSinceMovement: 5_000), 0)
    }

    // MARK: Airplane mode message

    func testNetworkErrorIsFriendly() {
        let text = LocationAccessPolicy.message(forLocationErrorCode: 2)
        XCTAssertNotNil(text)
        XCTAssertFalse(text!.contains("code"))
        XCTAssertTrue(text!.contains("Airplane"))
    }
}
