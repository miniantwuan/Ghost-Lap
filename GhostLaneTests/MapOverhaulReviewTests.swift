import XCTest
@testable import GhostLane

/// Test Engineer review of aada5fe (Ghost Lap map overhaul), Dec 2, 2026.
/// See docs/review-map-overhaul.md. The two `testCleanStop...` tests FAIL on aada5fe by design:
/// they reproduce finding F1 (auto-stop never settles on a clean stop) and pass once it is fixed.
final class MapOverhaulReviewTests: XCTestCase {
    private let dest = GeoPoint(latitude: 41.45, longitude: -82.20)
    private let policy = DrivePolicy()

    private func point(t: Double, east: Double, north: Double = 0, speed: Double?) -> BreadcrumbPoint {
        let p = dest.offset(east: east, north: north)
        return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: speed)
    }

    // MARK: F1 auto-stop on a clean stop

    /// A drive breadcrumb is only stored every 20 m (`ActivityMode.drive.breadcrumbSpacing`), so the
    /// last stored point before a stop is usually still at walking-plus speed (>= 1.5 m/s). A parked
    /// car then adds no more points. 0c1ca14 settled on wall-clock time from that last point;
    /// aada5fe's `lastMoving + 1 == points.count` returns `.wait` forever.
    func testCleanStopWhoseLastStoredBreadcrumbIsStillMovingSettles() {
        let pts = [
            point(t: 0, east: -300, speed: 12),
            point(t: 10, east: -180, speed: 12),
            point(t: 20, east: -60, speed: 9),
            point(t: 26, east: -20, speed: 4),   // last 20 m-spaced point while braking
        ]
        let decision = ArrivalTail.decision(points: pts, nowOffset: 26 + 120)
        guard case .finish(let arrival, _) = decision else {
            return XCTFail("parked for 120 s after a clean stop, auto-stop must settle; got \(decision) (F1)")
        }
        XCTAssertEqual(arrival, 26, accuracy: 10)
    }

    /// Same case through the real recording path: 1 Hz fixes, brake to 0, then 2 minutes parked
    /// with a few meters of jitter, stored with the drive breadcrumb spacing.
    func testCleanStopThroughTheRealBreadcrumbPathSettles() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var state = ActiveDriveState(routeID: UUID(), routeName: "R", startedAt: start, autoStarted: true)
        var east = -400.0
        var speed = 15.0
        var t = 0.0
        while speed > 0 {                       // cruise, then brake ~2.5 m/s^2
            let p = dest.offset(east: east, north: 0)
            _ = state.appendFix(latitude: p.latitude, longitude: p.longitude, rawSpeed: speed,
                                at: start.addingTimeInterval(t), minSpacing: ActivityMode.drive.breadcrumbSpacing)
            t += 1
            east += speed
            speed = t < 15 ? 15 : max(0, speed - 2.5)
        }
        let stoppedAt = t
        for i in 0..<120 {                      // parked, 0 m/s, +-3 m jitter
            let p = dest.offset(east: east + Double(i % 3) - 1, north: Double(i % 2) * 2)
            _ = state.appendFix(latitude: p.latitude, longitude: p.longitude, rawSpeed: 0,
                                at: start.addingTimeInterval(t), minSpacing: ActivityMode.drive.breadcrumbSpacing)
            t += 1
        }
        XCTAssertLessThan(dest.distance(to: state.points.last!.geo), policy.endTolerance(
            route: RouteGeometry(start: dest.offset(east: -5_000, north: 0), end: dest, radius: 250)))
        let decision = ArrivalTail.decision(points: state.points, nowOffset: t)
        guard case .finish(let arrival, _) = decision else {
            return XCTFail("2 min parked at the destination must auto-stop; got \(decision) (F1). "
                           + "Last stored speed: \(state.points.last?.speed ?? -1)")
        }
        XCTAssertEqual(arrival, stoppedAt, accuracy: 25, "end at the stop, not after the parked time")
    }

    /// The wander case aada5fe fixed must keep passing after the F1 fix (low-speed 20 m+ wander).
    func testParkedLowSpeedWanderStillSettles() {
        let pts = [
            point(t: 0, east: -100, speed: 10),
            point(t: 8, east: 0, speed: 0.4),
            point(t: 30, east: 22, speed: 0.2),
            point(t: 60, east: 0, north: 21, speed: 0.3),
        ]
        guard case .finish(let arrival, _) = ArrivalTail.decision(points: pts, nowOffset: 8 + 60) else {
            return XCTFail("low-speed wander must not block the settle")
        }
        XCTAssertEqual(arrival, 8, accuracy: 0.01)
    }

    // MARK: F3 units and the "half a mile off" report

    /// Radii are meters everywhere (RouteEditorView stepper 100...600 m). Start fires at radius + 25 m;
    /// aada5fe's `hasArrived` now accepts up to max(1.5 x radius, 150 m). At the editor maximum that is
    /// 900 m, more than half a mile (805 m): an arrival-zone stop of 45 s can end the run that far out.
    func testArrivalAndStartDistancesInMeters() {
        let halfMile = 804.672
        var detector = StartDetector()
        let id = UUID()
        let route = RouteGeometry(start: dest, end: dest.offset(east: 10_000, north: 0), radius: 250)
        XCTAssertFalse(detector.update(routeID: id, route: route, position: dest.offset(east: 240, north: 0)))
        XCTAssertFalse(detector.update(routeID: id, route: route, position: dest.offset(east: 270, north: 0)),
                       "inside the 25 m hysteresis band")
        XCTAssertTrue(detector.update(routeID: id, route: route, position: dest.offset(east: 280, north: 0)))
        XCTAssertEqual(policy.endTolerance(route: route), 375, accuracy: 0.001)
        let maxRadius = RouteGeometry(start: dest, end: dest.offset(east: 10_000, north: 0), radius: 600)
        XCTAssertEqual(policy.endTolerance(route: maxRadius), 900, accuracy: 0.001)
        XCTAssertGreaterThan(policy.endTolerance(route: maxRadius), halfMile,
                             "documents F3: at the 600 m editor maximum, auto-stop may fire > 0.5 mi out")
    }

    // MARK: F4 no cooldown after an auto-stop

    /// After an auto-stop at a destination that is also another route's start (the commute home),
    /// the detector is `inside` that start circle. One accepted fix (lastLocation allows 100 m accuracy)
    /// that lands past radius + 25 m starts a new auto drive: there is no cooldown or re-arm distance.
    func testOneBadFixAfterAutoStopCanStartTheReverseRoute() {
        var detector = StartDetector()
        let reverse = UUID()
        let home = dest.offset(east: 8_000, north: 0)
        let route = RouteGeometry(start: dest, end: home, radius: 250)
        XCTAssertFalse(detector.update(routeID: reverse, route: route, position: dest.offset(east: 200, north: 0)),
                       "parked 200 m from the pin, inside the reverse route's start circle")
        XCTAssertTrue(detector.update(routeID: reverse, route: route, position: dest.offset(east: 290, north: 0)),
                      "documents F4: a single 90 m GPS error re-triggers an auto-start (no cooldown)")
    }

    // MARK: Runaway guard (auto drives cannot run forever)

    func testAutoDriveCannotRunForever() {
        let route = RouteGeometry(start: dest, end: dest.offset(east: 10_000, north: 0), radius: 250)
        let cap = policy.maxDuration(route: route, typical: nil)
        XCTAssertEqual(cap, 5_400, accuracy: 0.001)
        let away = dest.offset(east: 5_000, north: 0)
        // Parked mid-route past the cap with no movement for 30 min: cancelled.
        XCTAssertEqual(policy.runningVerdict(elapsed: cap + 1, autoStarted: true, route: route,
                                             points: [point(t: 0, east: 0, speed: 10),
                                                      BreadcrumbPoint(lat: away.latitude, lon: away.longitude, t: cap + 1 - 1_800)],
                                             current: away, typicalDuration: nil),
                       .cancel(.tooLong))
        // Still creeping forward: ends at the hard cap (4 h minimum).
        let hard = policy.hardCap(cap)
        XCTAssertEqual(policy.runningVerdict(elapsed: hard + 1, autoStarted: true, route: route,
                                             points: [BreadcrumbPoint(lat: away.latitude, lon: away.longitude, t: hard)],
                                             current: away, typicalDuration: nil),
                       .cancel(.tooLong))
        // Overdue while parked at the destination: finishes (this is the only exit F1 leaves).
        XCTAssertEqual(policy.runningVerdict(elapsed: cap + 1, autoStarted: true, route: route,
                                             points: [], current: route.end, typicalDuration: nil),
                       .finishAtDestination)
    }

    // MARK: Camera policy (pure part; the MapKit side needs a device)

    func testHeadingResetIsRequestedEvenWhilePausedButTheViewSkipsItWhilePaused() {
        // shouldUpdateCamera says yes, but DriveView.updateLiveCamera returns early on followPaused.
        // Harmless today (every path that sets the reset also clears the pause); pinned so a change shows.
        XCTAssertTrue(LiveMapCamera.shouldUpdateCamera(followPaused: true, reappliesOnFix: false,
                                                       vehicleOffCamera: false, forceHeadingReset: true))
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: dest,
                                                       vehicle: dest.offset(east: LiveMapCamera.followPauseMeters, north: 0)),
                       "exactly at the slack does not pause")
        XCTAssertTrue(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: dest,
                                                      vehicle: dest.offset(east: LiveMapCamera.followPauseMeters + 1, north: 0)))
    }
}
