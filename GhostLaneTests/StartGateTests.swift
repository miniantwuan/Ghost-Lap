import XCTest
@testable import GhostLane

final class StartGateTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private var route: RouteGeometry {
        RouteGeometry(start: GeoPoint(latitude: 41.0, longitude: -81.7),
                      end: GeoPoint(latitude: 41.05, longitude: -81.7),
                      radius: 100)
    }

    func testAlreadyInsideAtStartBeginsImmediately() throws {
        let here = route.start.offset(east: 10, north: 10)
        XCTAssertTrue(StartGate.isInside(here, route: route))
        let event = StartGate.evaluate(previous: nil, current: here, currentTime: t0, currentSpeed: 5, route: route)
        XCTAssertEqual(event?.kind, .alreadyInside)
        XCTAssertEqual(event?.time, t0)
        XCTAssertEqual(event?.point.latitude ?? 0, here.latitude, accuracy: 1e-8)
    }

    func testOutsideAtStartStaysWaiting() throws {
        let here = route.start.offset(east: 400, north: 0)
        XCTAssertFalse(StartGate.isInside(here, route: route))
        XCTAssertNil(StartGate.evaluate(previous: nil, current: here, currentTime: t0, route: route))
    }

    func testEnteringTheCircleStartsAtTheBoundary() throws {
        let outside = route.start.offset(east: 250, north: 0)
        let inside = route.start.offset(east: 20, north: 0)
        let t1 = t0.addingTimeInterval(20)
        let event = try XCTUnwrap(StartGate.evaluate(previous: (outside, t0),
                                                     current: inside,
                                                     currentTime: t1,
                                                     route: route))
        XCTAssertEqual(event.kind, .entered)
        XCTAssertEqual(event.point.distance(to: route.start), route.radius, accuracy: 2)
        XCTAssertGreaterThan(event.time.timeIntervalSince(t0), 0)
        XCTAssertLessThan(event.time.timeIntervalSince(t0), 20)
    }

    func testPassingThroughBetweenTwoOutsideFixesStartsAtTheEntry() throws {
        // A 500 m hop that cuts through the 100 m start circle: both ends are outside.
        let a = route.start.offset(east: -250, north: 0)
        let b = route.start.offset(east: 250, north: 0)
        XCTAssertFalse(StartGate.isInside(a, route: route))
        XCTAssertFalse(StartGate.isInside(b, route: route))
        let closest = GeoPoint.closestPoint(onSegmentFrom: a, to: b, target: route.start)
        XCTAssertLessThan(closest.distance, 5, "the segment should go through the center")

        let t1 = t0.addingTimeInterval(20)
        let event = try XCTUnwrap(StartGate.evaluate(previous: (a, t0),
                                                     current: b,
                                                     currentTime: t1,
                                                     route: route))
        XCTAssertEqual(event.kind, .passedThrough)
        XCTAssertEqual(event.point.distance(to: route.start), route.radius, accuracy: 3)
        // Entry is the first (western) intersection, in the first half of the hop.
        XCTAssertLessThan(event.time.timeIntervalSince(t0), 12)
        XCTAssertGreaterThan(event.time.timeIntervalSince(t0), 4)
    }

    func testASegmentThatMissesTheCircleDoesNotStart() throws {
        let a = route.start.offset(east: 400, north: 400)
        let b = route.start.offset(east: 500, north: 400)
        XCTAssertNil(StartGate.evaluate(previous: (a, t0),
                                        current: b,
                                        currentTime: t0.addingTimeInterval(10),
                                        route: route))
    }

    func testTrimToStartDropsTheApproachAndRebasesTime() throws {
        let a = BreadcrumbPoint(lat: 41.01, lon: -81.7, t: 0, speed: 15)
        let gate = BreadcrumbPoint(lat: 41.0, lon: -81.7, t: 30, speed: 12)
        let b = BreadcrumbPoint(lat: 40.995, lon: -81.7, t: 50, speed: 14)
        let trimmed = StartGate.trimToStart(points: [a, gate, b], start: gate)
        XCTAssertEqual(trimmed.count, 2)
        XCTAssertEqual(trimmed[0].t, 0)
        XCTAssertEqual(trimmed[0].lat, gate.lat)
        XCTAssertEqual(trimmed[1].t, 20, accuracy: 0.01)
        XCTAssertEqual(trimmed[1].lat, b.lat)
    }

    // MARK: Dec 18 2026: a manual Start of a route run opens on leaving the circle

    func testManualStartInsideTheCircleWaitsUntilTheCarLeavesIt() throws {
        // Start tapped at the center; the car sits there for minutes, then drives east at 10 m/s.
        let parked = route.start.offset(east: 5, north: 0)
        let parkedFor: TimeInterval = 240
        XCTAssertNil(StartGate.evaluateExit(lastInside: (parked, t0), previous: (parked, t0), current: parked,
                                            currentTime: t0.addingTimeInterval(parkedFor), route: route),
                     "still inside: the clock has not started")
        let lastInside = (point: route.start.offset(east: 90, north: 0), time: t0.addingTimeInterval(parkedFor + 9))
        // At the edge (within r+25): GPS jitter there does not start the clock.
        let edge = route.start.offset(east: 115, north: 0)
        XCTAssertNil(StartGate.evaluateExit(lastInside: lastInside, previous: lastInside, current: edge,
                                            currentTime: t0.addingTimeInterval(parkedFor + 11.5), route: route))
        let out = route.start.offset(east: 140, north: 0)
        let event = try XCTUnwrap(StartGate.evaluateExit(lastInside: lastInside, previous: (edge, t0), current: out,
                                                         currentTime: t0.addingTimeInterval(parkedFor + 14),
                                                         route: route))
        XCTAssertEqual(event.kind, .left)
        XCTAssertEqual(event.point.distance(to: route.start), route.radius, accuracy: 2)
        // Crossing 100 m at 10 m/s from the 90 m fix: one second later. None of the 240 s parked counts.
        XCTAssertEqual(event.time.timeIntervalSince(t0), parkedFor + 10, accuracy: 0.3)
    }

    func testManualStartOutsideWaitsToEnterThenToLeave() throws {
        let outside = route.start.offset(east: -300, north: 0)
        let inside = route.start.offset(east: -20, north: 0)
        XCTAssertNil(StartGate.evaluateExit(lastInside: nil, previous: nil, current: outside,
                                            currentTime: t0, route: route))
        // Entering is not the start any more.
        XCTAssertNil(StartGate.evaluateExit(lastInside: nil, previous: (outside, t0), current: inside,
                                            currentTime: t0.addingTimeInterval(28), route: route))
        let out = route.start.offset(east: 180, north: 0)
        let event = try XCTUnwrap(StartGate.evaluateExit(lastInside: (inside, t0.addingTimeInterval(28)),
                                                         previous: (inside, t0.addingTimeInterval(28)),
                                                         current: out, currentTime: t0.addingTimeInterval(48),
                                                         route: route))
        XCTAssertEqual(event.kind, .left)
        XCTAssertEqual(event.time.timeIntervalSince(t0), 40, accuracy: 0.3)
    }

    func testAFastPassThroughTheCircleStartsWhereItLeftIt() throws {
        let a = route.start.offset(east: -250, north: 0)
        let b = route.start.offset(east: 250, north: 0)
        let event = try XCTUnwrap(StartGate.evaluateExit(lastInside: nil, previous: (a, t0), current: b,
                                                         currentTime: t0.addingTimeInterval(20), route: route))
        XCTAssertEqual(event.kind, .passedThrough)
        XCTAssertEqual(event.point.distance(to: route.start), route.radius, accuracy: 3)
        // The exit is the eastern intersection: 350 m of 500 m, so 14 s into the hop.
        XCTAssertEqual(event.time.timeIntervalSince(t0), 14, accuracy: 0.3)
        XCTAssertNil(StartGate.evaluateExit(lastInside: nil, previous: (route.start.offset(east: 400, north: 400), t0),
                                            current: route.start.offset(east: 500, north: 400),
                                            currentTime: t0.addingTimeInterval(10), route: route),
                     "a hop that misses the circle never starts")
    }

    func testWhichRunsOpenOnExit() {
        XCTAssertTrue(StartGate.opensOnExit(isTrack: false, onFootLapLine: false))
        XCTAssertFalse(StartGate.opensOnExit(isTrack: true, onFootLapLine: false))
        XCTAssertFalse(StartGate.opensOnExit(isTrack: false, onFootLapLine: true))
        XCTAssertTrue(StartGate.waitingCaption(opensOnExit: true).contains("leave"))
        XCTAssertTrue(StartGate.waitingCaption(opensOnExit: false).contains("reach"))
    }

    func testWaitingIsNotAwayTime() throws {
        XCTAssertFalse(StartGate.shouldApplyAwayRules(waitingForStart: true))
        XCTAssertTrue(StartGate.shouldApplyAwayRules(waitingForStart: false))
    }
}

/// Dec 14 2026: the Ready card's map of you and the start circle before an auto start.
final class StartPreviewTests: XCTestCase {
    private let start = GeoPoint(latitude: 41.0, longitude: -81.7)

    func testNoFixCentersOnTheStart() {
        let frame = StartPreview.frame(start: start, radius: 100, user: nil)
        XCTAssertEqual(frame.center, start)
        XCTAssertEqual(frame.spanMeters, 300, accuracy: 1e-9)
        XCTAssertEqual(StartPreview.status(start: start, radius: 100, user: nil), .waitingForLocation)
    }

    func testNearbyFramesYouAndTheCircle() {
        let user = start.offset(east: 1_000, north: 0)
        let frame = StartPreview.frame(start: start, radius: 100, user: user)
        XCTAssertEqual(frame.center.distance(to: start), 500, accuracy: 2)
        XCTAssertEqual(frame.spanMeters, 1_300, accuracy: 2)
        XCTAssertGreaterThan(frame.spanMeters / 2, frame.center.distance(to: user))
    }

    func testFarAwayShowsTheStart() {
        let frame = StartPreview.frame(start: start, radius: 100, user: start.offset(east: 10_000, north: 0))
        XCTAssertEqual(frame.center, start)
    }

    func testStatusInsideAndOutside() {
        XCTAssertEqual(StartPreview.status(start: start, radius: 100, user: start.offset(east: 50, north: 0)), .inside)
        guard case .outside(let m) = StartPreview.status(start: start, radius: 100,
                                                        user: start.offset(east: 400, north: 0)) else {
            return XCTFail("expected outside")
        }
        XCTAssertEqual(m, 300, accuracy: 2)
    }

    func testCaptions() {
        XCTAssertTrue(StartPreview.caption(.inside).contains("leave it"))
        XCTAssertTrue(StartPreview.caption(.outside(meters: 50)).contains("less than 0.1 mi"))
        XCTAssertTrue(StartPreview.caption(.outside(meters: 1_609.344)).contains("1.0 mi"))
    }
}
