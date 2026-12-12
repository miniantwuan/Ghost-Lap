import XCTest
@testable import GhostLane

/// Test Engineer re-check of 01389fb (fixes for the aada5fe review), Dec 2, 2026.
/// See docs/review-map-overhaul.md, "Re-check of 01389fb". `testRedLight...` FAILS on 01389fb by design (F5).
final class MapOverhaulRecheckTests: XCTestCase {
    private let dest = GeoPoint(latitude: 41.45, longitude: -82.20)
    private let policy = DrivePolicy()

    private func pt(_ t: Double, _ east: Double, speed: Double?) -> BreadcrumbPoint {
        let p = dest.offset(east: east, north: 0)
        return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: speed)
    }

    // MARK: F1 wall-clock settle, red light, creep

    /// Braking: the last stored (20 m spaced) breadcrumb is at t=26 doing 4 m/s; the car is actually
    /// stopped from t=30 at a red light until t=70 (40 s). It must still be waiting at t=71.
    /// F5: the 45 s clock starts at the last STORED moving point (t=26), not when the car stopped,
    /// so a 40 s light already counts as 45 s and the run ends with the car still at the light.
    func testRedLightUnder45SecondsAfterStoppingDoesNotEndTheRun() {
        let pts = [pt(0, -300, speed: 12), pt(10, -180, speed: 12), pt(20, -60, speed: 9), pt(26, -20, speed: 4)]
        let live = pt(70, -10, speed: 0)           // newest accepted fix, 0 m/s, not stored (< 20 m)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 71, live: live), .wait,
                       "stopped for only 41 s (t=30...71): must keep recording (F5)")
    }

    func testShortRedLightThenMovingAgainNeverEnds() {
        let pts = [pt(0, -300, speed: 12), pt(20, -60, speed: 9), pt(26, -20, speed: 4)]
        // Stopped t=30..50 (20 s), then accelerating: live fix moving.
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 50, live: pt(50, -10, speed: 0)), .wait)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 90, live: pt(90, 30, speed: 6)), .wait,
                       "a live moving tail keeps the session going however long since the last stored point")
    }

    func testTrafficCreepAboveStopSpeedNeverEnds() {
        // 2 m/s creep = a stored point every 10 s, all above stopSpeed (1.5 m/s).
        var pts: [BreadcrumbPoint] = []
        for i in 0..<12 { pts.append(pt(Double(i) * 10, -130 + Double(i) * 20, speed: 2.0)) }
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 115, live: pt(115, 100, speed: 2.0)), .wait)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 125, live: nil), .wait,
                       "last stored point 15 s ago and moving: still inside the 45 s window")
    }

    /// Documents a limit: creep BELOW 1.5 m/s (3.4 mph) for 45 s inside the arrival zone counts as parked.
    func testCreepBelowStopSpeedFor45SecondsCountsAsParked() {
        let pts = [pt(0, -100, speed: 10), pt(10, -60, speed: 8), pt(20, -40, speed: 1.0), pt(40, -20, speed: 1.0)]
        guard case .finish = ArrivalTail.decision(points: pts, nowOffset: 20 + 45, live: pt(65, -2, speed: 1.0)) else {
            return XCTFail("documented: slow creep under stopSpeed settles")
        }
    }

    func testOverdueCapArrivalIsTheLastMovingFixNotTheParkedTail() {
        let pts = [pt(0, -300, speed: 12), pt(20, -60, speed: 9), pt(26, -20, speed: 4)]
        // Parked since ~t=30; the cap fires at t=3,000 with fixes still arriving.
        XCTAssertEqual(ArrivalTail.arrivalOffset(points: pts, nowOffset: 3_000, live: pt(2_999, -10, speed: 0)),
                       26, accuracy: 0.001)
        // Still moving at the cap: arrival is the last moving fix, never "now".
        XCTAssertEqual(ArrivalTail.arrivalOffset(points: pts, nowOffset: 30, live: pt(30, -10, speed: 5)),
                       26, accuracy: 0.001)
    }

    // MARK: F3 accuracy gate and arrival zone

    func testArrivalZoneIsMinOfRadiusAnd100() {
        func zone(_ r: Double) -> Double {
            policy.arrivalRadius(route: RouteGeometry(start: dest.offset(east: -5_000, north: 0), end: dest, radius: r))
        }
        XCTAssertEqual(zone(80), 80)
        XCTAssertEqual(zone(100), 100)
        XCTAssertEqual(zone(250), 100)
        XCTAssertEqual(zone(600), 100, "about 330 ft, not the 900 m (0.56 mi) of aada5fe")
    }

    func testHasArrivedAccuracyGateAndZone() {
        let route = RouteGeometry(start: dest.offset(east: -5_000, north: 0), end: dest, radius: 250)
        let pts = (0...40).map { i in pt(Double(i) * 30, -5_000 + Double(i) * 125, speed: 15) }
        let near = dest.offset(east: 90, north: 0)
        func arrived(_ p: GeoPoint, _ acc: Double?) -> Bool {
            policy.hasArrived(elapsed: 1_250, points: pts, current: p, route: route, typicalDuration: 1_200, accuracy: acc)
        }
        XCTAssertTrue(arrived(near, nil))
        XCTAssertTrue(arrived(near, 30), "30 m is the limit and still counts")
        XCTAssertFalse(arrived(near, 30.1))
        XCTAssertFalse(arrived(near, -1), "negative accuracy = invalid fix")
        XCTAssertFalse(arrived(near, .nan))
        XCTAssertFalse(arrived(dest.offset(east: 120, north: 0), 5), "outside the 100 m arrival line")
        XCTAssertFalse(arrived(dest.offset(east: 200, north: 0), 5),
                       "documents the trade-off: parked 200 m from the pin (inside the old 375 m) no longer auto-stops")
    }

    /// Poor GPS at the destination (garage, urban canyon, accuracy 50 m): hasArrived never fires, so the only
    /// exits are a manual Stop and the overdue cap, which is NOT accuracy-gated.
    func testPoorGPSAtTheDestinationFallsBackToTheOverdueCapNotForever() {
        let route = RouteGeometry(start: dest.offset(east: -5_000, north: 0), end: dest, radius: 250)
        let pts = (0...40).map { i in pt(Double(i) * 30, -5_000 + Double(i) * 125, speed: 15) }
        XCTAssertFalse(policy.hasArrived(elapsed: 1_250, points: pts, current: dest, route: route,
                                         typicalDuration: 1_200, accuracy: 50))
        let cap = policy.maxDuration(route: route, typical: 1_200)
        XCTAssertEqual(policy.runningVerdict(elapsed: cap + 1, autoStarted: true, route: route, points: pts,
                                             current: dest.offset(east: 30, north: 0), typicalDuration: 1_200),
                       .finishAtDestination)
        XCTAssertEqual(cap, 3_000, accuracy: 0.001, "20+ extra minutes of recording with background location on")
    }

    // MARK: F3 / F4 start detector

    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func route(_ r: Double = 250) -> RouteGeometry {
        RouteGeometry(start: dest, end: dest.offset(east: 8_000, north: 0), radius: r)
    }

    func testPoorAccuracyFixesNeitherArmNorFire() {
        var d = StartDetector(); let id = UUID()
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest, now: t0, accuracy: 50), "50 m inside fix does not arm")
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest.offset(east: 400, north: 0), now: t0, accuracy: 5))
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest, now: t0, accuracy: -1))
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest, now: t0, accuracy: 30))
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest.offset(east: 280, north: 0), now: t0, accuracy: 31),
                       "a 31 m exit fix is ignored")
        XCTAssertTrue(d.update(routeID: id, route: route(), position: dest.offset(east: 280, north: 0), now: t0, accuracy: 30))
    }

    func testStartStillUsesRadiusPlus25() {
        var d = StartDetector(); let id = UUID()
        _ = d.update(routeID: id, route: route(), position: dest, now: t0, accuracy: 5)
        XCTAssertFalse(d.update(routeID: id, route: route(), position: dest.offset(east: 274, north: 0), now: t0, accuracy: 5))
        XCTAssertTrue(d.update(routeID: id, route: route(), position: dest.offset(east: 276, north: 0), now: t0, accuracy: 5),
                      "unchanged: r + 25 m (so 625 m at the 600 m editor maximum)")
        XCTAssertTrue(StartDetector.isDecisionAccuracy(30))
    }

    func testCooldownThenRearmBothRequired() {
        var d = StartDetector(); let a = UUID(), b = UUID()
        d.noteAutoStop(at: t0)
        XCTAssertFalse(d.allowsAutoStart(routeID: a, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(d.allowsAutoStart(routeID: a, at: t0.addingTimeInterval(181)), "cooldown over but not re-armed")
        // Poor inside fix does not re-arm.
        _ = d.update(routeID: a, route: route(), position: dest, now: t0.addingTimeInterval(200), accuracy: 60)
        XCTAssertFalse(d.allowsAutoStart(routeID: a, at: t0.addingTimeInterval(201)))
        // Good inside fix inside the cooldown does not allow yet, but re-arms for later.
        _ = d.update(routeID: a, route: route(), position: dest, now: t0.addingTimeInterval(100), accuracy: 5)
        XCTAssertFalse(d.allowsAutoStart(routeID: a, at: t0.addingTimeInterval(120)), "still cooling down")
        XCTAssertTrue(d.allowsAutoStart(routeID: a, at: t0.addingTimeInterval(181)))
        XCTAssertFalse(d.allowsAutoStart(routeID: b, at: t0.addingTimeInterval(181)), "re-arm is per route")
        // Exit during the cooldown does not start, and forgets "inside".
        XCTAssertFalse(d.update(routeID: a, route: route(), position: dest.offset(east: 300, north: 0),
                                now: t0.addingTimeInterval(150), accuracy: 5))
        XCTAssertFalse(d.update(routeID: a, route: route(), position: dest.offset(east: 400, north: 0),
                                now: t0.addingTimeInterval(400), accuracy: 5), "needs a fresh inside fix")
        _ = d.update(routeID: a, route: route(), position: dest, now: t0.addingTimeInterval(500), accuracy: 5)
        XCTAssertTrue(d.update(routeID: a, route: route(), position: dest.offset(east: 300, north: 0),
                               now: t0.addingTimeInterval(520), accuracy: 5))
    }

    /// Documents F6: if a route's start only ever yields fixes worse than 30 m (garage), after ANY session end it
    /// cannot re-arm, so neither the GPS backup nor a region exit may auto-start it again until reset()
    /// (relaunch, route edit, permission change). reset() clears it.
    func testRearmCanStayBlockedWithoutAGoodFixUntilReset() {
        var d = StartDetector(); let id = UUID()
        d.noteAutoStop(at: t0)
        for i in 0..<50 { _ = d.update(routeID: id, route: route(), position: dest, now: t0.addingTimeInterval(Double(i) * 60), accuracy: 45) }
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(86_400)), "a day later, still blocked")
        d.reset()
        XCTAssertTrue(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)))
    }

    /// Saving a route right after Stop rebuilds the geofences (reset()); the 3-minute cooldown must survive it.
    func testResetKeepsThePostStopCooldown() {
        var d = StartDetector(); let id = UUID()
        d.noteAutoStop(at: t0)
        d.reset()
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(30)), "a route save must not end the cooldown")
        XCTAssertFalse(d.allowsRegionExitStart(routeID: id, at: t0.addingTimeInterval(30)))
        XCTAssertTrue(d.allowsAutoStart(routeID: id, at: t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)))
    }

    func testNoCooldownUntilASessionHasEnded() {
        let d = StartDetector()
        XCTAssertTrue(d.allowsAutoStart(routeID: UUID(), at: t0), "fresh detector never blocks")
    }

    // MARK: C1 pure part

    func testOnlyAGestureEndCanPauseFollow() {
        let far = dest.offset(east: 500, north: 0)
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: far, vehicle: dest, isGestureEnd: false))
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: true, cameraCenter: far, vehicle: dest, isGestureEnd: true))
        XCTAssertTrue(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: far, vehicle: dest, isGestureEnd: true))
    }
}
