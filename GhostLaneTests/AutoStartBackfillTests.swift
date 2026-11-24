import XCTest
@testable import GhostLane

final class AutoStartBackfillTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 2_000_000)
    private let house = GeoPoint(latitude: 41.40, longitude: -82.30)

    private func fix(at seconds: TimeInterval, east: Double, north: Double = 0,
                     accuracy: Double = 8, speed: Double? = nil,
                     received: TimeInterval? = nil) -> (fix: FixSample, now: Date) {
        let timestamp = origin.addingTimeInterval(seconds)
        let point = house.offset(east: east, north: north)
        let fix = FixSample(point: point, timestamp: timestamp, horizontalAccuracy: accuracy, speed: speed)
        let now = origin.addingTimeInterval(received ?? seconds)
        return (fix, now)
    }

    private func buffer(_ samples: [(TimeInterval, Double, Double?, Double)]) -> AutoStartBackfill.Buffer {
        var buf = AutoStartBackfill.Buffer()
        for (t, east, speed, acc) in samples {
            let pair = fix(at: t, east: east, accuracy: acc, speed: speed)
            buf.append(pair.fix, now: pair.now)
        }
        return buf
    }

    func testBufferRejectsInaccurateOrStaleFixes() {
        var buf = AutoStartBackfill.Buffer()
        let now = origin
        buf.append(FixSample(point: house, timestamp: now, horizontalAccuracy: 21), now: now)
        buf.append(FixSample(point: house, timestamp: now, horizontalAccuracy: 50), now: now)
        buf.append(FixSample(point: house, timestamp: now, horizontalAccuracy: -1), now: now)
        buf.append(FixSample(point: house, timestamp: now.addingTimeInterval(-5), horizontalAccuracy: 8), now: now)
        XCTAssertTrue(buf.snapshot.isEmpty, "stale or inaccurate fixes must never enter the buffer")

        buf.append(FixSample(point: house, timestamp: now, horizontalAccuracy: 20), now: now.addingTimeInterval(0.4))
        XCTAssertEqual(buf.snapshot.count, 1)
    }

    func testPathStartsAtFirstMotionNotTheParkedClusterOrTheTrigger() {
        // Sit at the house for 40 s, then drive east 15 m/s for 20 s (~300 m, past a 250 m circle).
        var samples: [(TimeInterval, Double, Double?, Double)] = []
        for t in stride(from: 0.0, through: 40, by: 2) {
            samples.append((t, 0, 0.2, 8))
        }
        for t in stride(from: 42.0, through: 60, by: 2) {
            let east = (t - 40) * 15
            samples.append((t, east, 15, 8))
        }
        let buf = buffer(samples)
        let trigger = origin.addingTimeInterval(60)
        let result = AutoStartBackfill.path(from: buf.snapshot, triggerTime: trigger)
        XCTAssertNotNil(result)
        let crumbs = AutoStartBackfill.breadcrumbs(from: result!)
        XCTAssertEqual(crumbs.first?.t, 0)
        // First point is the first moving fix (~30 m east at t=42), not the house and not the
        // 300 m trigger.
        let start = result!.points.first!.point
        XCTAssertGreaterThan(house.distance(to: start), 20)
        XCTAssertLessThan(house.distance(to: start), 50)
        let end = result!.points.last!.point
        XCTAssertGreaterThan(house.distance(to: end), 250)
        XCTAssertEqual(result!.points.count, crumbs.count)
        XCTAssertGreaterThan(result!.points.count, 5)
        // Parked samples must not be on the path.
        XCTAssertTrue(result!.points.allSatisfy { house.distance(to: $0.point) > 15 })
    }

    func testPathRejectsInaccurateOrStaleBufferedFixes() {
        var buf = AutoStartBackfill.Buffer()
        // These must never be stored, even in the middle of a real start.
        let parked = fix(at: 0, east: 0, accuracy: 8, speed: 0)
        buf.append(parked.fix, now: parked.now)
        buf.append(FixSample(point: house.offset(east: 40, north: 0),
                             timestamp: origin.addingTimeInterval(3),
                             horizontalAccuracy: 55, speed: 12),
                   now: origin.addingTimeInterval(3))
        buf.append(FixSample(point: house.offset(east: 80, north: 0),
                             timestamp: origin.addingTimeInterval(6 - 5),
                             horizontalAccuracy: 8, speed: 12),
                   now: origin.addingTimeInterval(6))
        let moving = fix(at: 8, east: 80, accuracy: 8, speed: 12)
        buf.append(moving.fix, now: moving.now)
        let later = fix(at: 12, east: 140, accuracy: 8, speed: 12)
        buf.append(later.fix, now: later.now)

        let result = AutoStartBackfill.path(from: buf.snapshot, triggerTime: origin.addingTimeInterval(12))
        XCTAssertNotNil(result)
        XCTAssertTrue(result!.points.allSatisfy { $0.horizontalAccuracy <= 20 })
        XCTAssertTrue(result!.points.allSatisfy { $0.timestamp >= origin.addingTimeInterval(8 - 0.01) })
        XCTAssertEqual(result!.points.count, 2)
    }

    func testAlreadyMovingBufferStartsAtTheFirstGoodFix() {
        var samples: [(TimeInterval, Double, Double?, Double)] = []
        for t in stride(from: 0.0, through: 20, by: 2) {
            samples.append((t, t * 15, 15, 8))
        }
        let result = AutoStartBackfill.path(from: buffer(samples).snapshot,
                                            triggerTime: origin.addingTimeInterval(20))
        XCTAssertEqual(result?.points.first?.timestamp, origin)
        XCTAssertEqual(result?.points.count, 11)
    }

    func testEmptyOrParkedOnlyBufferReturnsNil() {
        XCTAssertNil(AutoStartBackfill.path(from: [], triggerTime: origin))
        var parked = AutoStartBackfill.Buffer()
        for t in stride(from: 0.0, through: 20, by: 2) {
            let pair = fix(at: t, east: 1, accuracy: 8, speed: 0.1)
            parked.append(pair.fix, now: pair.now)
        }
        XCTAssertNil(AutoStartBackfill.path(from: parked.snapshot, triggerTime: origin.addingTimeInterval(20)),
                     "a parked cluster must not be backfilled as the start of a drive")
    }

    func testSettleFallbackAllowsAWeakerFixAfterEightSeconds() {
        // The buffer rejects 35 m at insert (StartPathGate at receipt requires 20 m). path()
        // still applies the 8 s / 50 m fallback when re-checking a raw snapshot: a 35 m fix
        // two seconds after motion starts is dropped; one at 9 s is kept.
        let start = FixSample(point: house.offset(east: 25, north: 0), timestamp: origin,
                              horizontalAccuracy: 12, speed: 10)
        let earlyWeak = FixSample(point: house.offset(east: 50, north: 0),
                                  timestamp: origin.addingTimeInterval(2),
                                  horizontalAccuracy: 35, speed: 10)
        let lateWeak = FixSample(point: house.offset(east: 150, north: 0),
                                 timestamp: origin.addingTimeInterval(9),
                                 horizontalAccuracy: 35, speed: 10)
        let result = AutoStartBackfill.path(from: [start, earlyWeak, lateWeak],
                                            triggerTime: origin.addingTimeInterval(9))
        XCTAssertEqual(result?.points.count, 2)
        XCTAssertEqual(result?.points.last?.horizontalAccuracy, 35)
        XCTAssertEqual(result?.points.first?.horizontalAccuracy, 12)
    }

    func testBufferDropsFixesOlderThanTheWindow() {
        var buf = AutoStartBackfill.Buffer()
        let early = fix(at: 0, east: 0, accuracy: 8, speed: 0)
        buf.append(early.fix, now: early.now)
        let laterT = AutoStartBackfill.windowSeconds + 5
        let later = fix(at: laterT, east: 0, accuracy: 8, speed: 0)
        buf.append(later.fix, now: later.now)
        XCTAssertEqual(buf.snapshot.count, 1)
        XCTAssertEqual(buf.snapshot.first?.timestamp, later.fix.timestamp)
    }
}
