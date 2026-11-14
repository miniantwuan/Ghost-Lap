import Foundation
import XCTest
@testable import GhostLane

/// Pace display (min/mi) and auto-pause for walks and runs.
final class PaceAndAutoPauseTests: XCTestCase {
    private let origin = GeoPoint(latitude: 40, longitude: -74)

    // MARK: Pace formatting

    func testPaceFromSpeed() {
        // 8:00 /mi = 1609.344 m in 480 s.
        XCTAssertEqual(PaceFormat.string(metersPerSecond: 1_609.344 / 480), "8:00 /mi")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: 1_609.344 / 605), "10:05 /mi")
        XCTAssertEqual(PaceFormat.secondsPerMile(metersPerSecond: 1_609.344 / 900) ?? 0, 900, accuracy: 1e-9)
    }

    func testRoundingCarriesIntoTheNextMinute() {
        XCTAssertEqual(PaceFormat.clock(secondsPerMile: 719.5), "12:00", "11:59.5 rounds up, never 11:60")
        XCTAssertEqual(PaceFormat.clock(secondsPerMile: 59.5), "1:00")
        XCTAssertEqual(PaceFormat.clock(secondsPerMile: 59.4), "0:59")
        XCTAssertEqual(PaceFormat.clock(secondsPerMile: 719.49), "11:59")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: 1_609.344 / 719.5), "12:00 /mi")
    }

    func testInvalidAndStoppedSpeedsHaveNoPace() {
        XCTAssertEqual(PaceFormat.string(metersPerSecond: nil), "—")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: 0), "—", "no division by zero")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: -1), "—")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: .nan), "—")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: .infinity), "—")
        XCTAssertEqual(PaceFormat.string(metersPerSecond: 0.3), "—", "standing still is not a 90-minute mile")
        XCTAssertNotEqual(PaceFormat.string(metersPerSecond: 0.5), "—")
        XCTAssertEqual(PaceFormat.clock(secondsPerMile: .nan), "—")
        XCTAssertEqual(PaceFormat.spoken(metersPerSecond: 0), "no pace")
        XCTAssertEqual(PaceFormat.spoken(metersPerSecond: 1_609.344 / 605), "10 minutes 5 seconds per mile")
        XCTAssertEqual(PaceFormat.spoken(metersPerSecond: 1_609.344 / 480), "8 minutes per mile")
    }

    func testSpeedDisplayKeepsMphForDrives() {
        XCTAssertEqual(SpeedDisplay.string(metersPerSecond: 13.4112, mode: .drive), "30 mph")
        XCTAssertEqual(SpeedDisplay.string(metersPerSecond: 1_609.344 / 480, mode: .run), "8:00 /mi")
        XCTAssertEqual(SpeedDisplay.averageTitle(.drive), "Average")
        XCTAssertEqual(SpeedDisplay.topTitle(.drive), "Top speed")
        XCTAssertEqual(SpeedDisplay.averageTitle(.walk), "Avg pace")
        XCTAssertEqual(SpeedDisplay.topTitle(.run), "Best pace")
    }

    func testHeatmapLegendInPaceKeepsTheFastEnd() {
        // 3 mph (20:00 /mi) slow end, 7.5 mph (8:00 /mi) fast end.
        let scale = HeatmapScale(lowerMph: 3, upperMph: 7.5, bucketCount: SpeedHeatmap.defaultBucketCount)
        let mph = SpeedHeatmap.legend(for: scale)
        let pace = SpeedDisplay.legend(mph, mode: .run)
        XCTAssertEqual(pace.lowLabel, "20:00 /mi", "left / slow end of the ramp")
        XCTAssertEqual(pace.highLabel, "8:00 /mi", "right / fast end of the ramp is still the fastest")
        XCTAssertEqual(pace.lowMph, mph.lowMph, "the colour scale itself is unchanged")
        XCTAssertEqual(pace.highMph, mph.highMph)
        XCTAssertEqual(SpeedDisplay.legend(mph, mode: .drive), mph, "drive legend unchanged")
        // A slow end at a standstill shows "Stopped", not an absurd pace.
        let stopped = SpeedDisplay.legend(SpeedHeatmap.legend(for: HeatmapScale(lowerMph: 0, upperMph: 6, bucketCount: 9)), mode: .walk)
        XCTAssertEqual(stopped.lowLabel, "Stopped")
        XCTAssertEqual(stopped.highLabel, "10:00 /mi")
        let empty = SpeedDisplay.legend(SpeedHeatmap.legend(for: HeatmapScale(lowerMph: 0, upperMph: 0, bucketCount: 9)), mode: .walk)
        XCTAssertEqual(empty.lowLabel, "Stopped")
        XCTAssertFalse(empty.showsMid)
    }

    // MARK: Auto-pause

    /// Samples every `step` seconds walking north at `speed`, with a stop of `stop` seconds starting at `stopAt`.
    private func walk(total: Double, speed: Double, step: Double = 2,
                      stopAt: Double? = nil, stop: Double = 0) -> [AutoPause.Sample] {
        var samples: [AutoPause.Sample] = []
        var north = 0.0
        var t = 0.0
        var lastT = 0.0
        while t <= total {
            let stopped = stopAt.map { t > $0 && t <= $0 + stop } ?? false
            if !stopped { north += speed * (t - lastT) }
            samples.append(AutoPause.Sample(t: t, point: origin.offset(east: 0, north: north)))
            lastT = t
            t += step
        }
        return samples
    }

    func testSteadyWalkNeverPauses() {
        let samples = walk(total: 600, speed: 1.3)
        XCTAssertEqual(AutoPause.intervals(samples), [])
        XCTAssertEqual(AutoPause.movingTime(total: 600, pauses: []), 600)
    }

    func testStopIsExcludedFromMovingTime() throws {
        // Stopped for 60 s from t = 100.
        let samples = walk(total: 400, speed: 1.4, stopAt: 100, stop: 60)
        let pauses = AutoPause.intervals(samples)
        let pause = try XCTUnwrap(pauses.first)
        XCTAssertEqual(pauses.count, 1)
        XCTAssertEqual(pause.start, 100, accuracy: 0.001, "counted from when the speed dropped, not 5 s later")
        XCTAssertEqual(pause.end, 160, accuracy: 0.001)
        XCTAssertEqual(AutoPause.movingTime(total: 400, pauses: pauses), 340, accuracy: 0.001)
    }

    func testShortStopUnderFiveSecondsIsNotAPause() {
        let samples = walk(total: 200, speed: 1.4, stopAt: 50, stop: 4)
        XCTAssertEqual(AutoPause.intervals(samples), [])
    }

    func testResumeNeedsTheHysteresisSpeed() {
        // Stand 20 s, then shuffle at 0.6 m/s (between 0.5 and 0.8): still paused. Then walk at 1.2 m/s: resumes.
        var samples: [AutoPause.Sample] = []
        var north = 0.0
        for t in stride(from: 0.0, through: 20, by: 2) { samples.append(.init(t: t, point: origin.offset(east: 0, north: north))) }
        for t in stride(from: 22.0, through: 40, by: 2) { north += 1.2; samples.append(.init(t: t, point: origin.offset(east: 0, north: north))) }
        for t in stride(from: 42.0, through: 60, by: 2) { north += 2.4; samples.append(.init(t: t, point: origin.offset(east: 0, north: north))) }
        let pauses = AutoPause.intervals(samples)
        XCTAssertEqual(pauses.count, 1)
        XCTAssertEqual(pauses.first?.start ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(pauses.first?.end ?? -1, 40, accuracy: 0.001, "0.6 m/s does not resume; 1.2 m/s does")
        XCTAssertEqual(AutoPause.movingTime(total: 60, pauses: pauses), 20, accuracy: 0.001)
    }

    func testSparsePointsStillShowAStop() {
        // On foot points are stored every 5 m, so a 90 s stop is one long, slow segment.
        let samples: [AutoPause.Sample] = [
            .init(t: 0, point: origin), .init(t: 4, point: origin.offset(east: 0, north: 5)),
            .init(t: 94, point: origin.offset(east: 0, north: 10)),
            .init(t: 98, point: origin.offset(east: 0, north: 15)),
        ]
        let pauses = AutoPause.intervals(samples)
        XCTAssertEqual(pauses, [DrivePause(start: 4, end: 94)])
        XCTAssertEqual(AutoPause.movingTime(total: 98, pauses: pauses), 8, accuracy: 0.001)
    }

    func testOpenPauseAtTheEnd() {
        let samples = walk(total: 120, speed: 1.4, stopAt: 100, stop: 100)
        let result = AutoPause.evaluate(samples)
        XCTAssertTrue(result.pausedAtEnd)
        XCTAssertEqual(result.pauses.last?.start ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(result.pauses.last?.end ?? -1, 120, accuracy: 0.001)
    }

    func testMovingTimeClampsAndGuards() {
        XCTAssertEqual(AutoPause.movingTime(total: 100, pauses: [DrivePause(start: -10, end: 20), DrivePause(start: 90, end: 500)]), 70)
        XCTAssertEqual(AutoPause.movingTime(total: 0, pauses: []), 0)
        XCTAssertEqual(AutoPause.movingTime(total: .nan, pauses: []), 0)
        XCTAssertEqual(AutoPause.movingTime(total: 10, pauses: [DrivePause(start: 0, end: 50)]), 0)
        XCTAssertNil(AutoPause.averageSpeed(distanceMeters: 100, movingSeconds: 0))
        XCTAssertEqual(AutoPause.averageSpeed(distanceMeters: 100, movingSeconds: 50), 2)
        XCTAssertEqual(AutoPause.intervals([]), [])
        XCTAssertEqual(AutoPause.intervals([.init(t: 0, point: origin)]), [])
    }

    // MARK: Live captions

    func testLiveCaptionsOnlyOnFoot() throws {
        var drive = ActiveDriveState(routeID: UUID(), routeName: "R", startedAt: Date(timeIntervalSince1970: 0),
                                     autoStarted: false)
        XCTAssertNil(OnFootLive(state: drive, elapsed: 30), "drive screen unchanged")
        drive.activityRaw = "walk"
        drive.waitingForStart = true
        XCTAssertNil(OnFootLive(state: drive, elapsed: 30), "nothing while waiting for the start")

        var walk = ActiveDriveState(routeID: UUID(), routeName: "R", startedAt: Date(timeIntervalSince1970: 0),
                                    autoStarted: false, activityRaw: "walk")
        // Walk 104 m in 70 s (5.2 m points), then stand still for 30 s (fixes keep arriving, no new points).
        for i in 0...20 {
            let p = origin.offset(east: 0, north: Double(i) * 5.2)
            walk.appendFix(latitude: p.latitude, longitude: p.longitude, rawSpeed: 1.43,
                           at: Date(timeIntervalSince1970: Double(i) * 3.5), minSpacing: 5)
        }
        let end = origin.offset(east: 0, north: 104.5)
        for s in stride(from: 71.0, through: 100, by: 1) {
            walk.appendFix(latitude: end.latitude, longitude: end.longitude, rawSpeed: 0,
                           at: Date(timeIntervalSince1970: s), minSpacing: 5)
        }
        XCTAssertEqual(walk.points.count, 21, "standing adds no points, only the tail")
        let live = try XCTUnwrap(OnFootLive(state: walk, elapsed: 100))
        XCTAssertTrue(live.paused)
        XCTAssertEqual(live.elapsedCaption, "Auto-paused")
        XCTAssertEqual(live.movingSeconds, 70, accuracy: 0.5)
        XCTAssertTrue(live.paceCaption.hasSuffix("/mi avg"), live.paceCaption)
    }
}
