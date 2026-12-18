import Foundation
import XCTest
@testable import GhostLane

/// Sub-second crossing times on synthetic 1 Hz tracks (no noise): every crossing site goes
/// through `CrossingInterpolator` and lands within 0.1 s of the true time.
final class CrossingInterpolatorTests: XCTestCase {
    private let origin = GeoPoint(latitude: 41, longitude: -81.7)
    private let t0 = Date(timeIntervalSince1970: 3_000_000)

    /// Accelerating straight run north: s(t) = 14 t + 0.15 t² meters.
    private func along(_ t: Double) -> Double { 14 * t + 0.15 * t * t }
    /// True time at `meters` along the run.
    private func trueTime(_ meters: Double) -> Double {
        (-14 + (196 + 0.6 * meters).squareRoot()) / 0.3
    }
    private func point(_ meters: Double, east: Double = 0) -> GeoPoint { origin.offset(east: east, north: meters) }

    /// 1 Hz breadcrumbs from t = 0 to `seconds`.
    private func track(seconds: Int) -> [BreadcrumbPoint] {
        (0...seconds).map { i in
            let p = point(along(Double(i)))
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i))
        }
    }

    private func fixes(seconds: Int) -> [(point: GeoPoint, time: Date)] {
        (0...seconds).map { i in (point: point(along(Double(i))), time: t0.addingTimeInterval(Double(i))) }
    }

    func testStartGateEntryIsInterpolated() {
        // Start circle (radius 100) centered 1000 m along: entry at 900 m.
        let route = RouteGeometry(start: point(1_000), end: point(9_000), radius: 100)
        let entry = trueTime(900)
        let i = Int(entry.rounded(.down))
        let before = (point: point(along(Double(i))), time: t0.addingTimeInterval(Double(i)))
        let event = StartGate.evaluate(previous: before, current: point(along(Double(i + 1))),
                                       currentTime: t0.addingTimeInterval(Double(i + 1)), route: route)
        XCTAssertNotNil(event)
        XCTAssertEqual(event!.time.timeIntervalSince(t0), entry, accuracy: 0.1)
        XCTAssertGreaterThan(abs(Double(i + 1) - entry), 0.1, "the first fix past it would be off by more")
    }

    func testFinishEntryIsInterpolated() {
        let end = point(2_000)
        let hit = CrossingInterpolator.lastCircleEntry(along: fixes(seconds: 120), center: end, radius: 150)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.time.timeIntervalSince(t0), trueTime(1_850), accuracy: 0.1)
        XCTAssertEqual(hit!.point.distance(to: end), 150, accuracy: 0.5)
    }

    func testFinishWhenAlreadyInsideHasNoEntry() {
        let end = point(0)
        let hit = CrossingInterpolator.lastCircleEntry(along: Array(fixes(seconds: 5)), center: end, radius: 500)
        XCTAssertNil(hit, "the caller keeps the fix time")
    }

    func testAutoStartExitIsInterpolated() {
        let start = point(0)
        let hit = CrossingInterpolator.firstCircleExit(along: fixes(seconds: 60), center: start, radius: 120)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.time.timeIntervalSince(t0), trueTime(120), accuracy: 0.1)
        let last = CrossingInterpolator.lastCircleExit(along: fixes(seconds: 60), center: start, radius: 120)
        XCTAssertEqual(last?.time, hit?.time, "one exit: the first and the last are the same")
    }

    func testCheckpointSplitIsInterpolated() {
        let pts = track(seconds: 120)
        let split = SegmentMatching.split(name: "C", pin: point(1_234, east: 12), drive: pts)
        XCTAssertEqual(split.elapsed ?? -1, trueTime(1_234), accuracy: 0.1)
    }

    func testSegmentStartAndEndAreInterpolated() {
        let pts = track(seconds: 150)
        let pass = SegmentMatching.match(points: pts, start: point(777), end: point(2_345, east: -9))
        XCTAssertNotNil(pass)
        XCTAssertEqual(pass!.startElapsed, trueTime(777), accuracy: 0.1)
        XCTAssertEqual(pass!.endElapsed, trueTime(2_345), accuracy: 0.1)
    }

    func testAlternateRouteSplitToRejoinIsInterpolated() {
        let pts = track(seconds: 150)
        let elapsed = AlternateRoutes.branchElapsed(points: pts, split: point(555, east: 5), rejoin: point(1_999))
        XCTAssertEqual(elapsed ?? -1, trueTime(1_999) - trueTime(555), accuracy: 0.1)
    }

    func testTimeIsLinearAndClamped() {
        XCTAssertEqual(CrossingInterpolator.time(at: 0.25, from: 10, to: 14), 11)
        XCTAssertEqual(CrossingInterpolator.time(at: 2, from: 10, to: 14), 14)
        XCTAssertEqual(CrossingInterpolator.time(at: 0.5, from: 10, to: 8), 10, "a backwards pair has no duration")
    }

    func testExitNeedsInsideThenOutside() {
        XCTAssertNil(CrossingInterpolator.circleExit(from: point(500), at: 0, to: point(600), at: 1,
                                                     center: point(0), radius: 100))
        XCTAssertNil(CrossingInterpolator.circleEntry(from: point(0), at: 0, to: point(50), at: 1,
                                                      center: point(0), radius: 100))
    }
}
