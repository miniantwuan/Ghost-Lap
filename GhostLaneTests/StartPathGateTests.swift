import XCTest
@testable import GhostLane

final class StartPathGateTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func fix(accuracy: Double, beforeStart: TimeInterval = 0) -> FixSample {
        FixSample(point: GeoPoint(latitude: 41, longitude: -81.5),
                  timestamp: start.addingTimeInterval(-beforeStart),
                  horizontalAccuracy: accuracy)
    }

    func testFreshAccurateFixIsAccepted() {
        let now = start.addingTimeInterval(0.5)
        XCTAssertTrue(StartPathGate.accepts(accuracy: 20, timestamp: start, sessionStart: start, now: now))
        XCTAssertTrue(StartPathGate.accepts(accuracy: 8, timestamp: now, sessionStart: start, now: now))
        XCTAssertTrue(StartPathGate.accepts(fix(accuracy: 12), sessionStart: start, now: now))
    }

    func testPoorOrInvalidAccuracyIsDroppedAtTheStart() {
        let now = start.addingTimeInterval(0.5)
        XCTAssertFalse(StartPathGate.accepts(accuracy: 21, timestamp: start, sessionStart: start, now: now))
        XCTAssertFalse(StartPathGate.accepts(accuracy: 50, timestamp: start, sessionStart: start, now: now))
        XCTAssertFalse(StartPathGate.accepts(accuracy: -1, timestamp: start, sessionStart: start, now: now))
    }

    func testCachedOrStaleFixIsDropped() {
        let now = start
        // A cached location from well before the tap.
        XCTAssertFalse(StartPathGate.accepts(accuracy: 8, timestamp: start.addingTimeInterval(-5),
                                             sessionStart: start, now: now))
        // A fix whose timestamp is already stale relative to now.
        XCTAssertFalse(StartPathGate.accepts(accuracy: 8, timestamp: start.addingTimeInterval(-0.2),
                                             sessionStart: start, now: start.addingTimeInterval(3)))
    }

    func testAfterSettleTimeoutAWeakerValidFixIsAccepted() {
        let now = start.addingTimeInterval(StartPathGate.settleSeconds)
        // Still rejected if invalid or stale.
        XCTAssertFalse(StartPathGate.accepts(accuracy: -1, timestamp: now, sessionStart: start, now: now))
        XCTAssertFalse(StartPathGate.accepts(accuracy: 15, timestamp: start.addingTimeInterval(-5),
                                             sessionStart: start, now: now))
        // A settling 35 m fix is allowed once we have waited, so a garage start still gets a path.
        XCTAssertTrue(StartPathGate.accepts(accuracy: 35, timestamp: now, sessionStart: start, now: now))
        XCTAssertFalse(StartPathGate.accepts(accuracy: 80, timestamp: now, sessionStart: start, now: now))
    }

    func testJustBeforeSettleTimeoutStillRequiresTwentyMeters() {
        let now = start.addingTimeInterval(StartPathGate.settleSeconds - 0.1)
        XCTAssertFalse(StartPathGate.accepts(accuracy: 25, timestamp: now, sessionStart: start, now: now))
        XCTAssertTrue(StartPathGate.accepts(accuracy: 20, timestamp: now, sessionStart: start, now: now))
    }
}
