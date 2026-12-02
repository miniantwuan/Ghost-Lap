import XCTest
@testable import GhostLane

/// Test Engineer re-check of a324518 (F5 / F6 / C4 follow-ups), Dec 2, 2026.
/// See docs/review-map-overhaul.md, "Re-check of a324518".
final class MapOverhaulRecheckA324518Tests: XCTestCase {
    private let dest = GeoPoint(latitude: 41.45, longitude: -82.20)

    private func pt(_ t: Double, _ east: Double, speed: Double?) -> BreadcrumbPoint {
        let p = dest.offset(east: east, north: 0)
        return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: speed)
    }

    // MARK: F5 stop-start-stop and invalid speed

    /// A short roll at a light (speed above stopSpeed) clears stillSince; the 45 s clock
    /// restarts at the second stop, so the first 20 s at the line are not counted.
    func testShortRollAtALightRestartsTheSettleClock() {
        let pts = [pt(0, -300, speed: 12), pt(26, -20, speed: 4)]
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: nil, point: pt(26, -20, speed: 4), prior: nil))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: nil, point: pt(30, -10, speed: 0),
                                                     prior: pt(26, -20, speed: 4)) ?? -1, 30, accuracy: 0.01)
        // Roll forward ~2 s later.
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: 30, point: pt(50, 15, speed: 6),
                                                   prior: pt(30, -10, speed: 0)))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: nil, point: pt(60, 20, speed: 0),
                                                     prior: pt(50, 15, speed: 6)) ?? -1, 60, accuracy: 0.01)
        let live = pt(100, 20, speed: 0)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 100, live: live, stillSince: 60), .wait,
                       "40 s after the second stop must not settle")
        guard case .finish(let arrival, _) = ArrivalTail.decision(points: pts, nowOffset: 105, live: live,
                                                                  stillSince: 60) else {
            return XCTFail("expected settle 45 s after the second stop")
        }
        XCTAssertEqual(arrival, 60, accuracy: 0.01)
    }

    /// CoreLocation -1 / NaN becomes nil (`validSpeed`) and isMoving falls back to implied speed.
    /// A quiet parked stretch with no Doppler still arms stillSince; a large jump resets it.
    func testInvalidSpeedUsesImpliedMotionAndDoesNotArmOnAJump() {
        XCTAssertNil(BreadcrumbPoint.validSpeed(-1))
        XCTAssertNil(BreadcrumbPoint.validSpeed(.nan))
        XCTAssertEqual(BreadcrumbPoint.validSpeed(0), 0)

        let braking = pt(26, -20, speed: 4)
        // 4 s, 4 m: implied 1.0 m/s, under stopSpeed, so a nil-speed fix counts as still.
        let quiet = pt(30, -16, speed: nil)
        XCTAssertFalse(ArrivalTail.isMoving(quiet, previous: braking))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: nil, point: quiet, prior: braking) ?? -1,
                       30, accuracy: 0.01)

        // 1 s, 25 m jump: implied 25 m/s, treats as moving and clears stillSince.
        let jump = pt(31, 9, speed: nil)
        XCTAssertTrue(ArrivalTail.isMoving(jump, previous: quiet))
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: 30, point: jump, prior: quiet),
                     "a no-Doppler GPS jump resets stillSince and delays auto-stop")

        // Doppler 0 with the same jump must keep stillSince (speed wins over implied).
        let parked = pt(31, 9, speed: 0)
        XCTAssertFalse(ArrivalTail.isMoving(parked, previous: quiet))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: 30, point: parked, prior: quiet) ?? -1,
                       30, accuracy: 0.01)

        // appendFix with rawSpeed -1 follows the same path.
        var state = ActiveDriveState(routeID: UUID(), routeName: "R",
                                     startedAt: Date(timeIntervalSince1970: 0), autoStarted: true)
        let a = dest
        _ = state.appendFix(latitude: a.latitude, longitude: a.longitude, rawSpeed: 12,
                            at: Date(timeIntervalSince1970: 0), minSpacing: 20)
        let b = dest.offset(east: 4, north: 0)
        _ = state.appendFix(latitude: b.latitude, longitude: b.longitude, rawSpeed: -1,
                            at: Date(timeIntervalSince1970: 4), minSpacing: 20)
        XCTAssertEqual(state.stillSince ?? -1, 4, accuracy: 0.01,
                       "rawSpeed -1 over a short, slow step arms stillSince")
    }

    // MARK: F4 / F6 residual after cooldown

    /// Immediate restart is still blocked. After 180 s, a good fix still inside r+25 vetoes a
    /// region-exit start (F4 does not return for good GPS). A poor or missing fix does not veto,
    /// which is the F6 garage path and the remaining late-start hole.
    func testRegionExitAfterCooldownDoesNotRestartWhileAGoodFixIsStillInside() {
        var d = StartDetector()
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        let id = UUID()
        let route = RouteGeometry(start: dest, end: dest.offset(east: 8_000, north: 0), radius: 250)
        d.noteAutoStop(at: t0)
        XCTAssertFalse(d.allowsRegionExitStart(routeID: id, at: t0.addingTimeInterval(10)),
                       "cooldown still blocks a region exit (F4)")
        let later = t0.addingTimeInterval(StartDetector.cooldownSeconds + 1)
        XCTAssertTrue(d.allowsRegionExitStart(routeID: id, at: later))
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: dest.offset(east: 200, north: 0), accuracy: 20),
                       "a good fix still inside r+25 must veto the start (handleExit)")
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: dest.offset(east: 400, north: 0), accuracy: 50),
                       "a poor fix neither confirms nor vetoes: handleExit then starts (F6 / leftover late start)")
        XCTAssertFalse(d.allowsAutoStart(routeID: id, at: later),
                       "GPS backup stays blocked until a re-arm")
    }

    func testMissingOrStaleGoodFixDoesNotVetoARegionExit() {
        // Mirrors handleExit: the r+25 gate only runs when lastLocation is ≤30 m and <30 s old.
        // No such fix: the start proceeds after the cooldown (garage path).
        let d = StartDetector()
        let route = RouteGeometry(start: dest, end: dest.offset(east: 8_000, north: 0), radius: 250)
        XCTAssertFalse(d.isConfirmedOutside(route: route, position: dest.offset(east: 10, north: 0), accuracy: 8),
                       "an inside fix would veto — only if it is recent and good")
        XCTAssertFalse(StartDetector.isDecisionAccuracy(50))
        XCTAssertFalse(StartDetector.isDecisionAccuracy(-1))
    }

    // MARK: C4 watchdog edges (pure part)

    func testWatchdogDoesNotClearDuringTheFirst1500ms() {
        let t0 = Date(timeIntervalSince1970: 9_000)
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogAction(writtenAt: t0, pendingNorthUpFollow: true,
                                                                now: t0.addingTimeInterval(1.499)), .none,
                       "a write still animating at 1.499 s must not be cleared (C1 risk)")
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogSeconds, 1.5, accuracy: 0.001)
    }
}
