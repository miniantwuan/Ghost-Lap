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
}
