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

    /// Dec 18 2026: the clock starts at the start-circle exit, never at "motion" inside the circle. Before, GPS
    /// drift while parked counted as motion, so the longer the app was open the more time was added.
    func testRunStartsAtTheCircleExitHoweverLongTheAppWasOpen() throws {
        let radius = 250.0
        for parkedSeconds in [10.0, 60.0, 170.0] {
            // Parked at the house with GPS drifting 0 to 25 m (and a 3 m/s Doppler blip), then drive east at
            // 15 m/s from `parkedSeconds`.
            var samples: [(TimeInterval, Double, Double?, Double)] = []
            var t = 0.0
            while t < parkedSeconds {
                let drift = (Int(t) % 3 == 0) ? 25.0 : 3.0
                samples.append((t, drift, t == 4 ? 3 : 0.2, 8))
                t += 2
            }
            for step in 1...12 {
                let tt = parkedSeconds + Double(step) * 2
                samples.append((tt, Double(step) * 30, 15, 8))
            }
            let buf = buffer(samples)
            let exit = try XCTUnwrap(AutoStartBackfill.lastExit(buffer: buf.snapshot, recent: [],
                                                                center: house, radius: radius))
            // The car crosses 250 m at 250 / 15 ≈ 16.7 s after it starts moving, whatever came before.
            XCTAssertEqual(exit.time.timeIntervalSince(origin.addingTimeInterval(parkedSeconds)), 250.0 / 15, accuracy: 0.6,
                           "parked \(parkedSeconds) s")
            XCTAssertEqual(exit.point.distance(to: house), radius, accuracy: 2)

            let result = AutoStartBackfill.path(from: buf.snapshot, exitPoint: exit.point, exitTime: exit.time)
            XCTAssertEqual(result.startedAt, exit.time)
            let crumbs = AutoStartBackfill.breadcrumbs(from: result)
            XCTAssertEqual(crumbs.first?.t, 0)
            XCTAssertEqual(result.points.first?.point, exit.point)
            // Only fixes past the exit are kept: nothing from inside the circle.
            XCTAssertTrue(result.points.dropFirst().allSatisfy { $0.timestamp > exit.time })
            XCTAssertTrue(result.points.allSatisfy { house.distance(to: $0.point) >= radius - 1 })
            XCTAssertEqual(result.points.count, crumbs.count)
            XCTAssertGreaterThan(result.points.count, 1)
        }
    }

    func testLastExitUsesTheNewestFixesToo() throws {
        // The buffer holds the inside fix; the newest fix past the line is only in this batch.
        let inside = fix(at: 0, east: 200, accuracy: 8, speed: 15)
        var buf = AutoStartBackfill.Buffer()
        buf.append(inside.fix, now: inside.now)
        let outside = (point: house.offset(east: 300, north: 0), time: origin.addingTimeInterval(4))
        let exit = try XCTUnwrap(AutoStartBackfill.lastExit(buffer: buf.snapshot, recent: [outside],
                                                            center: house, radius: 250))
        XCTAssertEqual(exit.time.timeIntervalSince(origin), 2, accuracy: 0.1)
    }

    func testLastExitIsTheLatestWhenTheCarWentOutAndBackIn() throws {
        // Out to 300 m, back to 100 m, then out for real.
        var samples: [(TimeInterval, Double, Double?, Double)] = []
        let path: [Double] = [0, 100, 200, 300, 200, 100, 200, 300, 400]
        for (i, east) in path.enumerated() { samples.append((Double(i) * 4, east, 10, 8)) }
        let exit = try XCTUnwrap(AutoStartBackfill.lastExit(buffer: buffer(samples).snapshot, recent: [],
                                                            center: house, radius: 250))
        XCTAssertEqual(exit.time.timeIntervalSince(origin), 26, accuracy: 0.1)
    }

    func testPathDropsInaccurateBufferedFixesAfterTheExit() {
        let exitTime = origin.addingTimeInterval(4)
        let exitPoint = house.offset(east: 250, north: 0)
        let earlyWeak = FixSample(point: house.offset(east: 280, north: 0), timestamp: origin.addingTimeInterval(6),
                                  horizontalAccuracy: 35, speed: 15)
        let good = FixSample(point: house.offset(east: 310, north: 0), timestamp: origin.addingTimeInterval(8),
                             horizontalAccuracy: 8, speed: 15)
        let lateWeak = FixSample(point: house.offset(east: 460, north: 0), timestamp: origin.addingTimeInterval(14),
                                 horizontalAccuracy: 35, speed: 15)
        let before = FixSample(point: house.offset(east: 200, north: 0), timestamp: origin.addingTimeInterval(2),
                               horizontalAccuracy: 8, speed: 15)
        let result = AutoStartBackfill.path(from: [before, earlyWeak, good, lateWeak],
                                            exitPoint: exitPoint, exitTime: exitTime)
        // Exit, the good fix, and the weaker fix once 8 s have passed (StartPathGate's fallback).
        XCTAssertEqual(result.points.map(\.timestamp), [exitTime, good.timestamp, lateWeak.timestamp])
        XCTAssertEqual(result.points.first?.horizontalAccuracy, 8, "the exit takes the next fix's accuracy")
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
