import XCTest
@testable import GhostLane

final class GhostComparisonTests: XCTestCase {
    /// Straight north-south line, one sample every ~111 m (0.001 degree).
    private func line(count: Int, secondsPerPoint: Double) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            BreadcrumbPoint(lat: 40.0 + Double(i) * 0.001, lon: -74.0,
                            t: Double(i) * secondsPerPoint, speed: nil)
        }
    }

    func testElapsedInterpolatesAtSharedDistanceMarks() throws {
        let pts = line(count: 11, secondsPerPoint: 10)
        let profile = try XCTUnwrap(TrackDistanceProfile.build(pts))
        XCTAssertEqual(profile.length, 10 * 111.19, accuracy: 15)
        XCTAssertEqual(profile.elapsed(atDistance: 0), 0, accuracy: 0.01)
        XCTAssertEqual(profile.elapsed(atDistance: profile.length), 100, accuracy: 0.5)
        XCTAssertEqual(profile.elapsed(atDistance: profile.length / 2), 50, accuracy: 1.5)
        // Halfway between sample 2 (20 s, ~222 m) and sample 3 (30 s, ~333 m).
        let mid = (profile.distances[2] + profile.distances[3]) / 2
        XCTAssertEqual(profile.elapsed(atDistance: mid), 25, accuracy: 0.5)
    }

    func testStretchCountStaysBetweenFourAndEight() {
        XCTAssertEqual(GhostComparison.stretchCount(forMeters: 500), 4)
        XCTAssertEqual(GhostComparison.stretchCount(forMeters: 900), 4)
        XCTAssertEqual(GhostComparison.stretchCount(forMeters: 4_000), 5)
        XCTAssertEqual(GhostComparison.stretchCount(forMeters: 6_400), 8)
        XCTAssertEqual(GhostComparison.stretchCount(forMeters: 30_000), 8)
    }

    func testSameSpeedLongerTrackIsEvenAfterLengthNormalization() {
        // Ghost ~1.1 km in 100 s; drive continues at the same pace for extra samples.
        let ghost = line(count: 11, secondsPerPoint: 10)
        let drive = line(count: 16, secondsPerPoint: 10)
        let result = GhostComparison.compare(drive: drive, ghost: ghost)
        XCTAssertTrue(result.isReady)
        XCTAssertEqual(result.stretches.count, 4)
        for stretch in result.stretches {
            XCTAssertEqual(GhostDeltaStyle.state(stretch.delta), .even, "\(stretch.delta)")
            XCTAssertEqual(stretch.displayDelta, 0, accuracy: 0)
        }
        XCTAssertNil(result.worstLosingIndex)
        let shared = try! XCTUnwrap(TrackDistanceProfile.build(ghost)).length
        XCTAssertEqual(result.stretches.last?.endMeters ?? 0, shared, accuracy: 1)
    }

    func testSlowerMiddleStretchLosesTheMostTime() {
        let ghost = line(count: 31, secondsPerPoint: 10)
        var drive: [BreadcrumbPoint] = []
        var t = 0.0
        for i in 0..<31 {
            drive.append(BreadcrumbPoint(lat: 40.0 + Double(i) * 0.001, lon: -74.0, t: t, speed: nil))
            if i < 30 {
                t += (i >= 10 && i < 20) ? 20.0 : 10.0
            }
        }
        let result = GhostComparison.compare(drive: drive, ghost: ghost)
        XCTAssertTrue(result.isReady)
        let worstIndex = try! XCTUnwrap(result.worstLosingIndex)
        let worst = result.stretches[worstIndex]
        XCTAssertEqual(GhostDeltaStyle.state(worst.delta), .behind)
        XCTAssertGreaterThan(worst.delta, 30)
        // The slow third sits in the middle of the path, so the worst chip is not the first or last.
        XCTAssertGreaterThan(worstIndex, 0)
        XCTAssertLessThan(worstIndex, result.stretches.count - 1)
        XCTAssertGreaterThanOrEqual(worst.mapPoints.count, 2)
    }

    func testDeltasUnderTheEvenThresholdAreIgnored() {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let drive = (0..<11).map { i in
            BreadcrumbPoint(lat: 40.0 + Double(i) * 0.001, lon: -74.0,
                            t: Double(i) * 10 + (i == 10 ? 0.2 : 0), speed: nil)
        }
        let result = GhostComparison.compare(drive: drive, ghost: ghost)
        XCTAssertTrue(result.isReady)
        XCTAssertTrue(result.stretches.allSatisfy { GhostDeltaStyle.state($0.delta) == .even })
        XCTAssertNil(result.worstLosingIndex)
    }

    func testDegenerateAndMissingTracks() {
        let usable = line(count: 11, secondsPerPoint: 10)
        XCTAssertEqual(GhostComparison.compare(drive: [], ghost: usable).unavailable, .missingTrack)
        XCTAssertEqual(GhostComparison.compare(drive: usable, ghost: []).unavailable, .noGhostTrack)
        XCTAssertEqual(GhostComparison.compare(drive: [usable[0]], ghost: usable).unavailable, .missingTrack)

        let stuck = [BreadcrumbPoint(lat: 40, lon: -74, t: 0),
                     BreadcrumbPoint(lat: 40, lon: -74, t: 30)]
        XCTAssertEqual(GhostComparison.compare(drive: stuck, ghost: usable).unavailable, .missingTrack)

        let short = line(count: 3, secondsPerPoint: 10)   // ~222 m
        XCTAssertEqual(GhostComparison.compare(drive: short, ghost: usable).unavailable, .tooShort)
    }

    func testMissingSpeedStillAlignsByDistance() {
        let ghost = line(count: 11, secondsPerPoint: 10)
        let drive = (0..<11).map { i in
            BreadcrumbPoint(lat: 40.0 + Double(i) * 0.001, lon: -74.0,
                            t: Double(i) * 10, speed: nil)
        }
        let result = GhostComparison.compare(drive: drive, ghost: ghost)
        XCTAssertTrue(result.isReady)
        XCTAssertTrue(result.stretches.allSatisfy { GhostDeltaStyle.state($0.delta) == .even })
    }
}
