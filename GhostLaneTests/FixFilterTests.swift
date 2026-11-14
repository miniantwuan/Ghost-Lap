import Foundation
import XCTest
@testable import GhostLane

final class FixFilterTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let origin = GeoPoint(latitude: 40, longitude: -74)

    private func fix(_ seconds: Double, north: Double = 0, acc: Double = 5, speed: Double? = nil) -> FixSample {
        FixSample(point: origin.offset(east: 0, north: north), timestamp: t0.addingTimeInterval(seconds),
                  horizontalAccuracy: acc, speed: speed)
    }

    /// Evaluate with `now` equal to the fix time (a live, fresh fix).
    private func feed(_ f: inout FixFilter, _ s: FixSample) -> FixFilter.Decision {
        f.evaluate(s, now: s.timestamp)
    }

    func testInvalidAndInaccurateFixesAreDropped() {
        var f = FixFilter()
        XCTAssertEqual(feed(&f, fix(0, acc: -1)), .rejected(.invalidAccuracy))
        XCTAssertEqual(feed(&f, fix(0, acc: 50.5)), .rejected(.inaccurate))
        XCTAssertEqual(feed(&f, fix(0, acc: .nan)), .rejected(.invalidAccuracy))
        XCTAssertTrue(feed(&f, fix(0, acc: 25)).isAccepted)
    }

    func testFallbackUpTo50mOnlyAfter3sWithoutAGoodFix() {
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0, north: 0, acc: 5)).isAccepted)
        XCTAssertEqual(feed(&f, fix(1, north: 20, acc: 30)), .rejected(.fallbackNotNeeded))
        XCTAssertEqual(feed(&f, fix(2.9, north: 58, acc: 40)), .rejected(.fallbackNotNeeded))
        // Tunnel: 3 s without a good fix → 25–50 m fixes are kept, every second, no gap.
        XCTAssertTrue(feed(&f, fix(3, north: 60, acc: 40)).isAccepted)
        XCTAssertTrue(feed(&f, fix(4, north: 80, acc: 45)).isAccepted)
        XCTAssertTrue(feed(&f, fix(5, north: 100, acc: 50)).isAccepted)
        // Recovery: a good fix closes the fallback again for 3 s.
        XCTAssertTrue(feed(&f, fix(6, north: 120, acc: 6)).isAccepted)
        XCTAssertEqual(feed(&f, fix(7, north: 140, acc: 35)), .rejected(.fallbackNotNeeded))
        XCTAssertTrue(feed(&f, fix(8, north: 160, acc: 8)).isAccepted)
    }

    func testFallbackFixIsKeptWhenNoGoodFixEverArrived() {
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0, acc: 45)).isAccepted)
    }

    func testStaleAndCachedFixesAreDropped() {
        var f = FixFilter()
        let cached = fix(0)
        XCTAssertEqual(f.evaluate(cached, now: cached.timestamp.addingTimeInterval(2.5)), .rejected(.stale))
        XCTAssertTrue(f.evaluate(cached, now: cached.timestamp.addingTimeInterval(1.5)).isAccepted)
        XCTAssertEqual(feed(&f, fix(0, north: 5)), .rejected(.notNewer), "same timestamp as the last accepted")
        XCTAssertEqual(feed(&f, fix(-1, north: 5)), .rejected(.notNewer), "older than the last accepted")
        XCTAssertTrue(feed(&f, fix(1, north: 20)).isAccepted)
    }

    func testTeleportIsDropped() {
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0)).isAccepted)
        XCTAssertEqual(feed(&f, fix(1, north: 500)), .rejected(.teleport))
        // 75 m/s plus the 5 + 5 m allowance is fine; just beyond is not.
        XCTAssertTrue(feed(&f, fix(2, north: 84)).isAccepted)
        XCTAssertEqual(feed(&f, fix(3, north: 84 + 86)), .rejected(.teleport))
    }

    func testHonestNoisyFixesAreNotTeleports() {
        // Two 25 m fixes 1 s apart that jump 110 m: 60 m net after the allowance → 60 m/s, kept.
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0, acc: 25)).isAccepted)
        XCTAssertTrue(feed(&f, fix(1, north: 110, acc: 25)).isAccepted)
    }

    func testAccelerationFromDopplerIsDropped() {
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0, speed: 20)).isAccepted)
        XCTAssertEqual(feed(&f, fix(1, north: 30, speed: 40)), .rejected(.acceleration))
        XCTAssertTrue(feed(&f, fix(2, north: 45, speed: 28)).isAccepted, "8 m/s per 2 s is fine")
        // Without Doppler on one side the acceleration rule does not apply.
        XCTAssertTrue(feed(&f, fix(3, north: 70, speed: nil)).isAccepted)
    }

    func testOneBadAcceptCannotRejectEverythingForever() {
        // The first fix is a bad one 2 km away; real fixes then look like teleports against it.
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0, north: 2_000)).isAccepted)
        XCTAssertEqual(feed(&f, fix(1, north: 0)), .rejected(.teleport))
        XCTAssertEqual(feed(&f, fix(2, north: 20)), .rejected(.teleport))
        XCTAssertEqual(feed(&f, fix(3, north: 40)), .rejected(.teleport))
        XCTAssertEqual(f.consecutiveMotionRejections, FixFilter.reanchorAfterRejections)
        XCTAssertEqual(feed(&f, fix(4, north: 60)), .accepted(reanchored: true))
        XCTAssertEqual(f.consecutiveMotionRejections, 0)
        XCTAssertEqual(feed(&f, fix(5, north: 80)), .accepted(reanchored: false))
    }

    func testLongGapReanchors() {
        var f = FixFilter()
        XCTAssertTrue(feed(&f, fix(0)).isAccepted)
        XCTAssertEqual(feed(&f, fix(15, north: 1_500)), .accepted(reanchored: true))
    }

    func testValidSpeedNeedsValidSpeedAccuracy() {
        XCTAssertEqual(FixSample.validSpeed(speed: 12, speedAccuracy: 0.5), 12)
        XCTAssertNil(FixSample.validSpeed(speed: 12, speedAccuracy: -1))
        XCTAssertNil(FixSample.validSpeed(speed: -1, speedAccuracy: 0.5))
        XCTAssertEqual(FixSample.validSpeed(speed: 0, speedAccuracy: 0.3), 0)
    }
}
