import XCTest
@testable import GhostLane

final class ArrivalTailTests: XCTestCase {
    private let dest = GeoPoint(latitude: 41.45, longitude: -82.20)

    private func point(t: Double, east: Double, north: Double = 0, speed: Double? = nil) -> BreadcrumbPoint {
        let p = dest.offset(east: east, north: north)
        return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: speed)
    }

    /// A 51-mile-style tail: approach the destination from 400 m out, enter a 250 m circle, then
    /// park 40 m from the pin, with a few meters of GPS jitter after the stop.
    private func approachAndPark() -> [BreadcrumbPoint] {
        var pts: [BreadcrumbPoint] = []
        // t=0..20: 400 m → 0 m east of dest at 20 m/s, then a stop at 40 m past? Let's come from
        // west (negative east): t=0 at -400 m, t=20 at 0, t=22 at +20 (lot), t=24 stopped at +40.
        for t in stride(from: 0.0, through: 20, by: 2) {
            let east = -400 + t * 20
            pts.append(point(t: t, east: east, speed: 20))
        }
        pts.append(point(t: 22, east: 20, speed: 8))
        pts.append(point(t: 24, east: 40, speed: 0.2))
        // Stationary jitter around the parking spot.
        pts.append(point(t: 26, east: 43, north: 2, speed: 0.1))
        pts.append(point(t: 28, east: 38, north: -1, speed: 0.0))
        pts.append(point(t: 30, east: 41, north: 1, speed: 0.0))
        return pts
    }

    func testStillMovingInsideTheCircleWaits() {
        let pts = approachAndPark().filter { $0.t <= 22 }
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 22), .wait)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 40), .wait,
                       "less than settleSeconds after the last moving stretch must wait")
    }

    func testJustStoppedWaitsUntilSettled() {
        let pts = approachAndPark()
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 30), .wait)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 24 + 20), .wait)
    }

    func testSettledStopEndsAtTheParkingSpotNotTheCircleEntryOrTheJitter() {
        let pts = approachAndPark()
        // Circle entry is around east = -250 (between t=6 and t=8). The park is at t=24, east=+40.
        let now = 24 + ArrivalTail.settleSeconds
        let decision = ArrivalTail.decision(points: pts, nowOffset: now)
        guard case .finish(let arrival, let endIndex) = decision else {
            return XCTFail("expected to finish after \(ArrivalTail.settleSeconds)s parked, got \(decision)")
        }
        XCTAssertEqual(arrival, 24, accuracy: 0.01)
        let end = ArrivalTail.trimmed(pts, endIndex: endIndex)
        XCTAssertEqual(end.last!.t, 24, accuracy: 0.01)
        let destDistance = dest.distance(to: end.last!.geo)
        XCTAssertLessThan(destDistance, 50, "end should be the parking spot, not the 250 m circle entry")
        XCTAssertGreaterThan(dest.distance(to: pts.first { $0.t >= 8 && $0.t <= 10 }!.geo), 150)
        XCTAssertTrue(end.allSatisfy { $0.t <= 24 + 0.01 }, "trailing jitter after the stop must be dropped")
        XCTAssertGreaterThan(end.count, 5)
    }

    func testQuietGPSAfterTheLastMovingFixFinishesAtThatFix() {
        // Parked car stops sending fixes once it is still. The last point is the stop.
        let pts = [
            point(t: 100, east: -80, speed: 12),
            point(t: 110, east: 30, speed: 0.3),
        ]
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 110), .wait)
        let later = 110 + ArrivalTail.settleSeconds
        let decision = ArrivalTail.decision(points: pts, nowOffset: later)
        guard case .finish(let arrival, let endIndex) = decision else {
            return XCTFail("expected finish once the parked car goes quiet, got \(decision)")
        }
        XCTAssertEqual(arrival, 110, accuracy: 0.01)
        XCTAssertEqual(endIndex, 1)
        XCTAssertEqual(ArrivalTail.trimmed(pts, endIndex: endIndex).count, 2)
    }

    func testParkedWithLargeGPSJitterStillSettles() {
        // 0c1ca14's still-cluster used only 15 m around the last point, so wander > 15 m
        // while parked reset the settle clock and auto-stop never fired.
        var pts = approachAndPark()
        pts.append(point(t: 36, east: 40, north: 25, speed: 0.2))
        pts.append(point(t: 48, east: 60, north: 5, speed: 0.3))
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 48), .wait)
        let later = 24 + ArrivalTail.settleSeconds
        let decision = ArrivalTail.decision(points: pts, nowOffset: later)
        guard case .finish(let arrival, let endIndex) = decision else {
            return XCTFail("expected to finish after \(ArrivalTail.settleSeconds)s at low speed despite >15 m jitter, got \(decision)")
        }
        XCTAssertEqual(arrival, 24, accuracy: 0.01, "end at the first park, not a later jitter fix")
        XCTAssertEqual(pts[endIndex].t, 24, accuracy: 0.01)
    }

    func testStillCrawlingDoesNotSettleOnPositionAlone() {
        // A live fix that is still moving keeps the session running, even 45 s after the last
        // stored breadcrumb (drive spacing can be quiet while the car is creeping).
        let pts = [
            point(t: 0, east: -80, speed: 12),
            point(t: 10, east: 20, speed: 8),
            point(t: 20, east: 25, speed: 8),
        ]
        let live = point(t: 20 + ArrivalTail.settleSeconds, east: 30, speed: 8)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 20 + ArrivalTail.settleSeconds, live: live), .wait)
    }

    func testQuietPeriodAfterLastMovingBreadcrumbSettlesOnTheGuardTick() {
        // F1 / sparse fixes: a run-guard tick with no new breadcrumbs still settles 45 s
        // after the last moving stored point (a parked car often stores nothing more).
        let pts = [
            point(t: 0, east: -80, speed: 12),
            point(t: 20, east: -20, speed: 3),
        ]
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 20 + 20), .wait)
        let later = 20 + ArrivalTail.settleSeconds
        guard case .finish(let arrival, let endIndex) = ArrivalTail.decision(points: pts, nowOffset: later) else {
            return XCTFail("expected settle on wall-clock after the last moving breadcrumb")
        }
        XCTAssertEqual(arrival, 20, accuracy: 0.01)
        XCTAssertEqual(endIndex, 1)
    }

    func testOverdueCapArrivalUsesTheLastMovingFixNotNow() {
        // F2: even when the cap fires before settle completes, saved duration starts at the stop.
        let pts = [
            point(t: 0, east: -200, speed: 12),
            point(t: 40, east: 0, speed: 4),
        ]
        let now: TimeInterval = 60  // 20 s parked, not yet 45
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: now), .wait)
        XCTAssertEqual(ArrivalTail.arrivalOffset(points: pts, nowOffset: now), 40, accuracy: 0.01)
    }

    func testTrimDropsPointsAfterTheStop() {
        let pts = approachAndPark()
        let stop = pts.firstIndex(where: { $0.t == 24 }) ?? 0
        let kept = ArrivalTail.trimmed(pts, endIndex: stop)
        XCTAssertEqual(kept.last?.t, 24)
        XCTAssertLessThan(kept.count, pts.count)
        XCTAssertTrue(kept.allSatisfy { $0.t <= 24 })
    }

    func testStillSinceStartsTheClockWhenTheCarStopped() {
        // Last stored breadcrumb is still braking at t=26; the car actually stops at t=30.
        let pts = [
            point(t: 0, east: -300, speed: 12),
            point(t: 10, east: -180, speed: 12),
            point(t: 20, east: -60, speed: 9),
            point(t: 26, east: -20, speed: 4),
        ]
        let live = point(t: 70, east: -10, speed: 0)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 71, live: live, stillSince: 30), .wait,
                       "41 s after the real stop must not settle")
        let later = ArrivalTail.decision(points: pts, nowOffset: 75, live: point(t: 75, east: -10, speed: 0),
                                         stillSince: 30)
        guard case .finish(let arrival, let endIndex) = later else {
            return XCTFail("expected finish 45 s after stillSince, got \(later)")
        }
        XCTAssertEqual(arrival, 30, accuracy: 0.01, "saved arrival is when the car stopped, not t=26")
        XCTAssertEqual(endIndex, 3)
    }

    func testStillLiveWithoutStillSinceDoesNotUseTheLastBrakingBreadcrumb() {
        // The F5 snapshot: only a still live fix at t=70, no tracked stillSince.
        let pts = [
            point(t: 0, east: -300, speed: 12),
            point(t: 26, east: -20, speed: 4),
        ]
        let live = point(t: 70, east: -10, speed: 0)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 71, live: live), .wait)
        guard case .finish(let arrival, _) = ArrivalTail.decision(points: pts, nowOffset: 70 + 45, live: live) else {
            return XCTFail("expected settle 45 s after the still live fix when stillSince is unknown")
        }
        XCTAssertEqual(arrival, 26, accuracy: 0.01, "without stillSince, arrival stays the last moving breadcrumb")
    }

    func testStaleMovingTailDoesNotBlockTheCleanStop() {
        // F1: last tail is the stored braking point; no more fixes arrive.
        let pts = [
            point(t: 0, east: -80, speed: 12),
            point(t: 26, east: -20, speed: 4),
        ]
        let stale = pts.last
        let later = 26 + ArrivalTail.settleSeconds
        guard case .finish(let arrival, _) = ArrivalTail.decision(points: pts, nowOffset: later, live: stale) else {
            return XCTFail("a stale moving tail must not block F1 wall-clock settle")
        }
        XCTAssertEqual(arrival, 26, accuracy: 0.01)
    }

    func testUpdatedStillSinceResetsOnAMovingFix() {
        let moving = point(t: 26, east: -20, speed: 4)
        let still = point(t: 30, east: -10, speed: 0)
        let laterStill = point(t: 70, east: -10, speed: 0)
        let movingAgain = point(t: 80, east: 20, speed: 6)
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: nil, point: moving, prior: nil))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: nil, point: still, prior: moving) ?? -1, 30, accuracy: 0.01)
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: 30, point: laterStill, prior: still) ?? -1, 30, accuracy: 0.01)
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: 30, point: movingAgain, prior: laterStill))
    }

    func testAppendFixTracksStillSinceFromTheLiveTail() {
        var state = ActiveDriveState(routeID: UUID(), routeName: "R", startedAt: Date(timeIntervalSince1970: 0),
                                     autoStarted: true)
        _ = state.appendFix(latitude: 41.45, longitude: -82.20, rawSpeed: 12, at: Date(timeIntervalSince1970: 0),
                            minSpacing: 20)
        XCTAssertNil(state.stillSince)
        // A still fix closer than 20 m updates tail and stillSince, but is not stored.
        let dest = GeoPoint(latitude: 41.45, longitude: -82.20).offset(east: 5, north: 0)
        XCTAssertFalse(state.appendFix(latitude: dest.latitude, longitude: dest.longitude, rawSpeed: 0,
                                       at: Date(timeIntervalSince1970: 30), minSpacing: 20))
        XCTAssertEqual(state.stillSince ?? -1, 30, accuracy: 0.01)
        XCTAssertEqual(state.points.count, 1)
        let dest2 = dest.offset(east: 2, north: 0)
        XCTAssertFalse(state.appendFix(latitude: dest2.latitude, longitude: dest2.longitude, rawSpeed: 0,
                                       at: Date(timeIntervalSince1970: 70), minSpacing: 20))
        XCTAssertEqual(state.stillSince ?? -1, 30, accuracy: 0.01, "later still fixes keep the first stillSince")
    }

    func testInaccurateJumpDoesNotResetStillSince() {
        let dest = GeoPoint(latitude: 41.45, longitude: -82.20)
        func pt(_ t: Double, _ east: Double, speed: Double?, acc: Double? = nil) -> BreadcrumbPoint {
            let p = dest.offset(east: east, north: 0)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: speed, acc: acc)
        }
        let quiet = pt(30, -16, speed: nil)
        // 25 m jump in 1 s, no accuracy: implied speed still counts (unchanged TE case).
        let bare = pt(31, 9, speed: nil)
        XCTAssertTrue(ArrivalTail.isMoving(bare, previous: quiet))
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: 30, point: bare, prior: quiet))
        // Same jump, accuracy 50 m (>= jump): implied motion is ignored.
        let noisy = pt(31, 9, speed: nil, acc: 50)
        XCTAssertFalse(ArrivalTail.isMoving(noisy, previous: quiet))
        XCTAssertEqual(ArrivalTail.updatedStillSince(previous: 30, point: noisy, prior: quiet) ?? -1,
                       30, accuracy: 0.01)
        // Tight accuracy (5 m) on a 25 m jump is a real move.
        let tight = pt(31, 9, speed: nil, acc: 5)
        XCTAssertTrue(ArrivalTail.isMoving(tight, previous: quiet))
        XCTAssertNil(ArrivalTail.updatedStillSince(previous: 30, point: tight, prior: quiet))
    }

    func testWaitArrivalOffsetUsesStillSince() {
        let pts = [
            point(t: 0, east: -200, speed: 12),
            point(t: 26, east: -20, speed: 4),
        ]
        let live = point(t: 40, east: -10, speed: 0)
        XCTAssertEqual(ArrivalTail.decision(points: pts, nowOffset: 40, live: live, stillSince: 30), .wait)
        XCTAssertEqual(ArrivalTail.arrivalOffset(points: pts, nowOffset: 40, live: live, stillSince: 30),
                       30, accuracy: 0.01, "cap-ended arrival is when the car stopped, not t=26")
        XCTAssertEqual(ArrivalTail.arrivalOffset(points: pts, nowOffset: 40, live: live),
                       26, accuracy: 0.01, "without stillSince, arrival stays the last moving breadcrumb")
    }

    func testAppendFixIgnoresAPoorAccuracyNoDopplerJump() {
        var state = ActiveDriveState(routeID: UUID(), routeName: "R",
                                     startedAt: Date(timeIntervalSince1970: 0), autoStarted: true)
        let start = GeoPoint(latitude: 41.45, longitude: -82.20)
        _ = state.appendFix(latitude: start.latitude, longitude: start.longitude, rawSpeed: 0,
                            at: Date(timeIntervalSince1970: 30), minSpacing: 20, accuracy: 5)
        XCTAssertEqual(state.stillSince ?? -1, 30, accuracy: 0.01)
        let jumped = start.offset(east: 25, north: 0)
        _ = state.appendFix(latitude: jumped.latitude, longitude: jumped.longitude, rawSpeed: -1,
                            at: Date(timeIntervalSince1970: 31), minSpacing: 20, accuracy: 50)
        XCTAssertEqual(state.stillSince ?? -1, 30, accuracy: 0.01,
                       "a no-Doppler jump smaller than the fix accuracy must not reset stillSince")
    }

    // MARK: Arrival at the line (ArrivalCrossingTracker)

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func feed(_ tracker: inout ArrivalCrossingTracker, east: Double, at seconds: Double, radius: Double = 150) {
        tracker.observe(point: dest.offset(east: east, north: 0), time: t0.addingTimeInterval(seconds),
                        center: dest, radius: radius)
    }

    func testArrivalIsTheInterpolatedCrossingNotTheFirstFixInside() {
        // 30 m/s toward the destination, one fix a second, no fix on the 150 m line itself. The line is
        // crossed 2/3 of the way from -170 m to -140 m, at t = 1.667 s.
        var tracker = ArrivalCrossingTracker()
        feed(&tracker, east: -200, at: 0)
        feed(&tracker, east: -170, at: 1)
        feed(&tracker, east: -140, at: 2)
        let deciding = dest.offset(east: -140, north: 0)
        let arrival = tracker.arrival(decidingPoint: deciding, decidingTime: t0.addingTimeInterval(2), notBefore: t0)
        XCTAssertEqual(arrival.time.timeIntervalSince(t0), 1 + 20.0 / 30.0, accuracy: 0.02,
                       "arrival is the moment the path crossed the 150 m line, not the fix 10 m past it")
        XCTAssertEqual(arrival.point.distance(to: dest), 150, accuracy: 0.5)
    }

    func testSameDriveTimedTheSameWhicheverFixLandsPastTheLine() {
        // Two runs at the same speed whose fixes fall at different places relative to the line must both be
        // timed at the line: 13.3 m/s, line at 150 m, reached at t = 15 s from 350 m out.
        for phase in [0.0, 0.3, 0.7] {
            var tracker = ArrivalCrossingTracker()
            var t = phase
            var lastEast = 0.0
            while t <= 20 {
                lastEast = -350 + 13.333 * t
                feed(&tracker, east: lastEast, at: t)
                if dest.offset(east: lastEast, north: 0).distance(to: dest) <= 150 { break }
                t += 1
            }
            let arrival = tracker.arrival(decidingPoint: dest.offset(east: lastEast, north: 0),
                                          decidingTime: t0.addingTimeInterval(t), notBefore: t0)
            XCTAssertEqual(arrival.time.timeIntervalSince(t0), 15, accuracy: 0.05, "phase \(phase)")
        }
    }

    func testGoingBackOutsideForgetsAnEarlierCrossing() {
        var tracker = ArrivalCrossingTracker()
        feed(&tracker, east: -160, at: 0)
        feed(&tracker, east: -140, at: 1)   // in (GPS jitter or a pass along the edge)
        feed(&tracker, east: -170, at: 2)   // back out
        feed(&tracker, east: -150.0 - 10, at: 3)
        feed(&tracker, east: -130, at: 4)   // in again: crossing between -160 and -130, at t = 3.333
        let arrival = tracker.arrival(decidingPoint: dest.offset(east: -130, north: 0),
                                      decidingTime: t0.addingTimeInterval(4), notBefore: t0)
        XCTAssertEqual(arrival.time.timeIntervalSince(t0), 3 + 10.0 / 30.0, accuracy: 0.02)
    }

    func testStayingInsideKeepsTheFirstCrossing() {
        var tracker = ArrivalCrossingTracker()
        feed(&tracker, east: -170, at: 0)
        feed(&tracker, east: -130, at: 1)
        feed(&tracker, east: -100, at: 2)
        feed(&tracker, east: -60, at: 3)
        let arrival = tracker.arrival(decidingPoint: dest.offset(east: -60, north: 0),
                                      decidingTime: t0.addingTimeInterval(3), notBefore: t0)
        XCTAssertEqual(arrival.time.timeIntervalSince(t0), 0.5, accuracy: 0.02,
                       "a later deciding fix (the first was too inaccurate) still times the run at the line")
    }

    func testNoFixOutsideUsesTheDecidingFix() {
        var tracker = ArrivalCrossingTracker()
        feed(&tracker, east: -100, at: 5)
        let deciding = dest.offset(east: -90, north: 0)
        let arrival = tracker.arrival(decidingPoint: deciding, decidingTime: t0.addingTimeInterval(6), notBefore: t0)
        XCTAssertEqual(arrival.time.timeIntervalSince(t0), 5, accuracy: 0.001,
                       "a run that began inside the area is timed at its first fix inside")
        let fresh = ArrivalCrossingTracker()
        let none = fresh.arrival(decidingPoint: deciding, decidingTime: t0.addingTimeInterval(6), notBefore: t0)
        XCTAssertEqual(none, ArrivalCrossingTracker.Crossing(point: deciding, time: t0.addingTimeInterval(6)))
    }

    func testACrossingBeforeTheStartIsNotUsed() {
        var tracker = ArrivalCrossingTracker()
        feed(&tracker, east: -170, at: 0)
        feed(&tracker, east: -130, at: 1)
        let deciding = dest.offset(east: -120, north: 0)
        let arrival = tracker.arrival(decidingPoint: deciding, decidingTime: t0.addingTimeInterval(9),
                                      notBefore: t0.addingTimeInterval(2))
        XCTAssertEqual(arrival.time, t0.addingTimeInterval(9))
        tracker.reset()
        XCTAssertNil(tracker.entry)
        XCTAssertNil(tracker.lastOutside)
    }
}
