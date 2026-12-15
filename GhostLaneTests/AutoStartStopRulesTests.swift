import XCTest
@testable import GhostLane

/// Dec 2026 TestFlight report: opening the app at home (inside a start circle) started a drive.
/// Also: Stop at any speed, and auto-stop at the arrival crossing.
final class AutoStartStopRulesTests: XCTestCase {
    private let id = UUID()
    private let home = GeoPoint(latitude: 39.0, longitude: -105.0)
    private var route: RouteGeometry { RouteGeometry(start: home, end: home.offset(east: 0, north: 8_000), radius: 250) }
    private let t0 = Date(timeIntervalSince1970: 5_000_000)

    private func at(_ meters: Double) -> GeoPoint { home.offset(east: meters, north: 0) }

    /// Feeds one fix `s` seconds after t0, timestamped then (fresh) unless `age` says otherwise.
    private func feed(_ d: inout StartDetector, _ meters: Double, acc: Double = 8, s: Double,
                      age: Double = 0) -> Bool {
        let now = t0.addingTimeInterval(s)
        return d.observe(routeID: id, route: route, position: at(meters), accuracy: acc,
                         timestamp: now.addingTimeInterval(-age), now: now)
    }

    // MARK: 1. Opening the app inside the start circle never starts

    func testOpeningInsideWithGoodFixesNeverStarts() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        for i in 0..<120 { XCTAssertFalse(feed(&d, Double(i % 5) * 20, s: Double(i))) }
    }

    func testPoorFirstFixAtLaunchIsNotAMoveOut() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        // Wi-Fi/cell fixes far "outside" with poor accuracy, then good inside fixes.
        XCTAssertFalse(feed(&d, 600, acc: 65, s: 0))
        XCTAssertFalse(feed(&d, 700, acc: 100, s: 1))
        XCTAssertFalse(feed(&d, 10, s: 2))
        XCTAssertFalse(feed(&d, 600, acc: 65, s: 3))
        XCTAssertFalse(feed(&d, 650, acc: 31, s: 4))
    }

    func testCachedFixesFromBeforeLaunchNeverDecide() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        // A cached inside fix from before launch, then cached outside ones: none count.
        XCTAssertFalse(feed(&d, 10, s: 0, age: 600))
        XCTAssertFalse(feed(&d, 500, s: 1, age: 300))
        XCTAssertFalse(feed(&d, 520, s: 2, age: 300))
        // Stale against the wall clock even if after launch.
        XCTAssertFalse(feed(&d, 540, s: 30, age: StartDetector.maxStartFixAge + 1))
        XCTAssertFalse(feed(&d, 560, s: 31, age: StartDetector.maxStartFixAge + 1))
    }

    func testInsideStateFromBeforeTheAppWasOpenedIsDropped() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 0))   // seen at home last time
        // Phone closed, driven elsewhere, app opened outside: no start.
        d.noteLaunch(at: t0.addingTimeInterval(3_600))
        XCTAssertFalse(feed(&d, 2_000, s: 3_601))
        XCTAssertFalse(feed(&d, 2_020, s: 3_602))
        XCTAssertFalse(feed(&d, 2_040, s: 3_603))
    }

    func testRegionExitAtLaunchWithNoGoodFixNeverStarts() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteRegionExit(routeID: id, at: t0.addingTimeInterval(1))   // iOS reports an exit right after opening
        for s in stride(from: 2.0, through: 400, by: 1) {
            XCTAssertFalse(feed(&d, 30, acc: 65, s: s), "weak indoor GPS for \(s) s must not start")
        }
        XCTAssertFalse(d.hasPendingRegionExit(routeID: id, at: t0.addingTimeInterval(400)), "the window lapses")
    }

    func testRegionExitAtLaunchWithGoodInsideFixesNeverStarts() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteRegionExit(routeID: id, at: t0)
        for s in 1...200 { XCTAssertFalse(feed(&d, 15, s: Double(s))) }
    }

    /// A good fix just outside r but within r+25 (still at home, never "inside") cancels a pending
    /// region exit, so two later stray fixes far out cannot start a drive.
    func testGoodFixNearHomeCancelsAPendingRegionExit() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteRegionExit(routeID: id, at: t0.addingTimeInterval(1))
        XCTAssertTrue(d.hasPendingRegionExit(routeID: id, at: t0.addingTimeInterval(2)))
        XCTAssertFalse(feed(&d, 260, s: 2), "r+10: still home")
        XCTAssertFalse(d.hasPendingRegionExit(routeID: id, at: t0.addingTimeInterval(3)), "the exit is cancelled")
        XCTAssertFalse(feed(&d, 500, s: 10))
        XCTAssertFalse(feed(&d, 540, s: 11), "no exit edge left: two far fixes alone do not start")
    }

    /// After the cancel, a real departure still starts through the GPS edge.
    func testRealDepartureStillStartsAfterARegionExitIsCancelled() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteRegionExit(routeID: id, at: t0.addingTimeInterval(1))
        XCTAssertFalse(feed(&d, 20, s: 2), "inside: cancels the exit and sets inside")
        XCTAssertFalse(feed(&d, 290, s: 20), "past r+25: the GPS exit edge")
        XCTAssertFalse(feed(&d, 340, s: 22))
        XCTAssertTrue(feed(&d, 360, s: 23))
    }

    func testOneGPSJumpBeyondThresholdDoesNotStart() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 1))
        XCTAssertFalse(feed(&d, 400, s: 2), "one good-looking jump")
        XCTAssertFalse(feed(&d, 20, s: 3))
        XCTAssertFalse(feed(&d, 410, s: 4), "the count restarted")
        XCTAssertFalse(feed(&d, 15, s: 5))
    }

    // MARK: Starts on real movement

    func testStartsAfterTwoGoodFixesBeyondRPlus75() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 1))
        XCTAssertFalse(feed(&d, 200, s: 10))
        XCTAssertFalse(feed(&d, 280, s: 14), "past r+25 is only the exit edge")
        XCTAssertFalse(feed(&d, 320, s: 16), "r+70: not yet r+75")
        XCTAssertFalse(feed(&d, 330, s: 17), "first fix beyond r+75")
        XCTAssertTrue(feed(&d, 350, s: 18), "second consecutive fix beyond r+75")
        XCTAssertFalse(feed(&d, 380, s: 19), "fires once")
        XCTAssertEqual(StartDetector.startConfirmMeters, 75, accuracy: 0.001)
        XCTAssertEqual(StartDetector.requiredConfirmingFixes, 2)
    }

    func testPoorFixBetweenConfirmingFixesIsIgnoredNotCounted() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 1))
        XCTAssertFalse(feed(&d, 340, s: 10))
        XCTAssertFalse(feed(&d, 900, acc: 80, s: 11))
        XCTAssertTrue(feed(&d, 360, s: 12))
    }

    func testGarageRegionExitStartsWhenFirstGoodFixesAreFarOutside() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 5, acc: 70, s: 1))   // garage: weak GPS inside
        d.noteRegionExit(routeID: id, at: t0.addingTimeInterval(40))
        XCTAssertFalse(feed(&d, 500, acc: 12, s: 45))
        XCTAssertTrue(feed(&d, 540, acc: 12, s: 46))
    }

    func testCooldownAfterASessionStillBlocksAStart() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteAutoStop(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 1))
        XCTAssertFalse(feed(&d, 400, s: 2))
        XCTAssertFalse(feed(&d, 420, s: 3), "inside the 180 s cooldown")
        d.noteRegionExit(routeID: id, at: t0.addingTimeInterval(10))
        XCTAssertFalse(feed(&d, 440, s: 11))
        XCTAssertFalse(feed(&d, 460, s: 12), "a region exit in the cooldown is ignored")
    }

    // MARK: 2. Stop at any speed

    func testStopIsAvailableAtSpeed() {
        let decisions: [StopDecision] = [.save, .discard(.tooShort), .offerSaveAnyway(.didNotReachDestination)]
        for decision in decisions {
            let action = DriveSafety.stopAction(decision, moving: true)
            XCTAssertTrue(action == .finishNow || action == .saveAnywayNow,
                          "a confirmed Stop while moving always ends the run (\(decision) → \(action))")
        }
        XCTAssertTrue(DriveSafety.stopNeedsConfirm(moving: true, confirmed: false), "moving asks first")
        XCTAssertEqual(SessionNoun.endThis(.drive), "End drive?")
        XCTAssertEqual(SessionNoun.end(.drive), "End drive")
        XCTAssertEqual(SessionNoun.keepGoing(.drive), "Keep driving")
        XCTAssertEqual(SessionNoun.endThis(.walk), "End walk?")
    }

    // MARK: 3. Auto-stop at the arrival crossing

    private let policy = DrivePolicy()

    /// A straight 8 km run at about 20 m/s, one breadcrumb every 20 m.
    private func path(toMeters meters: Double) -> [BreadcrumbPoint] {
        stride(from: 0.0, through: meters, by: 20).map { m in
            let p = home.offset(east: 0, north: m)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: m / 20, speed: 20, acc: 5)
        }
    }

    func testArrivalCrossingStopsImmediatelyAtTheCrossingFixTime() {
        let pts = path(toMeters: 7_880)
        let crossing = route.end.offset(east: 0, north: -90)   // 90 m before the pin, still at speed
        let elapsed = 7_880.0 / 20
        XCTAssertTrue(policy.hasArrived(elapsed: elapsed, points: pts, current: crossing, route: route,
                                        typicalDuration: 400, accuracy: 10))
        XCTAssertEqual(ArrivalTail.crossingFinish(points: pts, crossingOffset: elapsed),
                       .finish(arrivalOffset: elapsed, endIndex: pts.count - 1),
                       "no 45 s settle: finish at the crossing fix")
    }

    func testPoorAccuracyCrossingIsIgnored() {
        let pts = path(toMeters: 7_880)
        let crossing = route.end.offset(east: 0, north: -90)
        XCTAssertFalse(policy.hasArrived(elapsed: 394, points: pts, current: crossing, route: route,
                                         typicalDuration: 400, accuracy: 31))
        XCTAssertFalse(policy.hasArrived(elapsed: 394, points: pts, current: crossing, route: route,
                                         typicalDuration: 400, accuracy: 65))
    }

    func testOutsideTheArrivalAreaDoesNotStop() {
        let pts = path(toMeters: 7_780)
        // Inside a 250 m geofence but outside the 100 m arrival area.
        let near = route.end.offset(east: 0, north: -200)
        XCTAssertFalse(policy.hasArrived(elapsed: 389, points: pts, current: near, route: route,
                                         typicalDuration: 400, accuracy: 5))
    }

    func testCrossingFinishKeepsOnlyBreadcrumbsUpToTheCrossing() {
        let pts = path(toMeters: 400)   // t = 0...20 s
        XCTAssertEqual(ArrivalTail.crossingFinish(points: pts, crossingOffset: 10.5),
                       .finish(arrivalOffset: 10.5, endIndex: 10))
        XCTAssertEqual(ArrivalTail.crossingFinish(points: pts, crossingOffset: .nan), .wait)
        XCTAssertEqual(ArrivalTail.crossingFinish(points: pts, crossingOffset: -1), .wait)
    }

    /// The coordinator's end is idempotent (`finishDrive` returns when no session is active). The pure
    /// part: once a crossing finished a run, re-evaluating the same or a later fix yields the same
    /// arrival, so a second trigger (the geofence entry or the guard tick) cannot change the result.
    func testRepeatedCrossingEvaluationIsStable() {
        let pts = path(toMeters: 7_880)
        let first = ArrivalTail.crossingFinish(points: pts, crossingOffset: 394)
        let trimmed: [BreadcrumbPoint]
        if case .finish(_, let end) = first { trimmed = ArrivalTail.trimmed(pts, endIndex: end) } else { trimmed = pts }
        XCTAssertEqual(ArrivalTail.crossingFinish(points: trimmed, crossingOffset: 394), first)
    }
}

/// Dec 14 2026 TestFlight note: with a route picked on the Drive screen, auto start should begin the
/// moment the driver crosses the start line, not about a minute later.
final class QuickStartTests: XCTestCase {
    private let id = UUID()
    private let home = GeoPoint(latitude: 39.0, longitude: -105.0)
    private var route: RouteGeometry { RouteGeometry(start: home, end: home.offset(east: 0, north: 8_000), radius: 250) }
    private let t0 = Date(timeIntervalSince1970: 5_000_000)

    private func feed(_ d: inout StartDetector, _ meters: Double, acc: Double = 8, s: Double,
                      quick: Bool = true) -> Bool {
        let now = t0.addingTimeInterval(s)
        return d.observe(routeID: id, route: route, position: home.offset(east: meters, north: 0),
                         accuracy: acc, timestamp: now, now: now, quickStart: quick)
    }

    func testPickedRouteStartsOnTheFirstFixPastTheLine() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 200, s: 1), "inside the circle")
        XCTAssertFalse(feed(&d, 260, s: 2), "past r but not r+25")
        XCTAssertTrue(feed(&d, 285, s: 3), "first good fix past r+25 starts at once")
        XCTAssertFalse(feed(&d, 300, s: 4), "fires once")
    }

    func testOtherRoutesStillWaitForTheConfirmingFixes() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 200, s: 1, quick: false))
        XCTAssertFalse(feed(&d, 285, s: 3, quick: false))
        XCTAssertFalse(feed(&d, 330, s: 5, quick: false))
        XCTAssertTrue(feed(&d, 340, s: 6, quick: false))
    }

    func testOpeningOutsideTheCircleNeverQuickStarts() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 285, s: 1))
        XCTAssertFalse(feed(&d, 300, s: 2), "no good inside fix seen yet")
    }

    func testOneGPSJumpFromHomeDoesNotQuickStart() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 10, s: 1))
        XCTAssertFalse(feed(&d, 600, s: 2), "590 m in one second is a GPS jump")
        XCTAssertFalse(feed(&d, 15, s: 3))
    }

    func testPoorFixPastTheLineDoesNotQuickStart() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 200, s: 1))
        XCTAssertFalse(feed(&d, 290, acc: 60, s: 3), "worse than 30 m")
        XCTAssertTrue(feed(&d, 300, s: 4))
    }

    func testCooldownStillBlocksAQuickStart() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        d.noteAutoStop(at: t0)
        XCTAssertFalse(feed(&d, 200, s: 1))
        XCTAssertFalse(feed(&d, 290, s: 3), "inside the 180 s cooldown")
    }

    func testDepartureCheckAllowsRealSpeedsAndRejectsJumps() {
        var d = StartDetector()
        d.noteLaunch(at: t0)
        XCTAssertFalse(feed(&d, 240, s: 1))
        let tenSecondsLater = t0.addingTimeInterval(11)
        XCTAssertTrue(d.isBelievableDeparture(routeID: id, to: home.offset(east: 500, north: 0), at: tenSecondsLater))
        XCTAssertFalse(d.isBelievableDeparture(routeID: id, to: home.offset(east: 2_000, north: 0), at: tenSecondsLater))
        XCTAssertFalse(d.isBelievableDeparture(routeID: UUID(), to: home, at: tenSecondsLater), "no inside fix")
    }
}

/// Dec 15 2026 (R5-L1): a route run restored after Ghost Lap was closed is finished at the destination when its
/// stored track already got there, instead of being thrown away as a tracking gap or paused as an absence.
final class RestoredArrivalTests: XCTestCase {
    private let home = GeoPoint(latitude: 39.0, longitude: -105.0)
    private let policy = DrivePolicy()
    /// 8 km due north, 250 m geofence: arrival area 100 m, end tolerance 375 m.
    private var route: RouteGeometry { RouteGeometry(start: home, end: home.offset(east: 0, north: 8_000), radius: 250) }
    private let speed = 15.0

    /// Points every 60 m north at 15 m/s up to `meters`, then `parked` still points at `parkAt` a minute apart.
    private func track(to meters: Double, parkAt: Double? = nil, parked: Int = 0, acc: Double? = 8) -> [BreadcrumbPoint] {
        var points = stride(from: 0.0, through: meters, by: 60).map { d -> BreadcrumbPoint in
            let g = home.offset(east: 0, north: d)
            return BreadcrumbPoint(lat: g.latitude, lon: g.longitude, t: d / speed, speed: speed, acc: acc)
        }
        if let parkAt, parked > 0, let lastT = points.last?.t {
            let g = home.offset(east: 0, north: parkAt)
            for i in 1...parked {
                points.append(BreadcrumbPoint(lat: g.latitude, lon: g.longitude, t: lastT + Double(i) * 60, speed: 0, acc: acc))
            }
        }
        return points
    }

    func testARunParkedAtTheDestinationFinishesAtTheCrossing() throws {
        let points = track(to: 7_980, parkAt: 8_000, parked: 3)
        let finish = try XCTUnwrap(ArrivalTail.restoredFinish(points: points, route: route, policy: policy,
                                                             typicalDuration: nil))
        // The path crossed into the 100 m arrival area 7,900 m from home.
        XCTAssertEqual(finish.arrivalOffset, 7_900 / speed, accuracy: 1)
        XCTAssertEqual(route.end.distance(to: finish.point), 100, accuracy: 2)
        XCTAssertLessThanOrEqual(points[finish.endIndex].t, finish.arrivalOffset)
        XCTAssertGreaterThan(points[finish.endIndex + 1].t, finish.arrivalOffset, "the parked points are trimmed")
    }

    func testARunThatStoppedShortIsNotFinished() {
        XCTAssertNil(ArrivalTail.restoredFinish(points: track(to: 6_000, parkAt: 6_000, parked: 3), route: route,
                                                policy: policy, typicalDuration: nil))
    }

    func testDrivingOnPastTheDestinationIsNotAnArrival() {
        // Through the arrival area and 2 km beyond: the car did not stay, so the gap and away rules decide.
        XCTAssertNil(ArrivalTail.restoredFinish(points: track(to: 10_000), route: route, policy: policy,
                                                typicalDuration: nil))
    }

    func testAPoorFixInsideCountsWhenTheCarStayedThere() {
        // Garage GPS: 60 m accuracy would not decide a live auto-stop, but the car parked at the destination.
        let points = track(to: 7_980, parkAt: 8_000, parked: 2, acc: 60)
        XCTAssertNotNil(ArrivalTail.restoredFinish(points: points, route: route, policy: policy, typicalDuration: nil))
    }

    func testARunTooShortForTheRouteIsNotFinished() {
        // Usual time 30 minutes: arriving in under 9 minutes fails the 40% floor, as it would live.
        XCTAssertNil(ArrivalTail.restoredFinish(points: track(to: 7_980, parkAt: 8_000, parked: 3), route: route,
                                                policy: policy, typicalDuration: 1_800))
    }

    func testTooFewPointsIsNotFinished() {
        XCTAssertNil(ArrivalTail.restoredFinish(points: [], route: route, policy: policy, typicalDuration: nil))
    }
}
