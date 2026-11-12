import XCTest
@testable import GhostLane

final class DriveTrackTests: XCTestCase {

    func testValidSpeedRejectsNegativeAndNonFinite() {
        XCTAssertNil(BreadcrumbPoint.validSpeed(-1))
        XCTAssertNil(BreadcrumbPoint.validSpeed(.nan))
        XCTAssertNil(BreadcrumbPoint.validSpeed(.infinity))
        XCTAssertEqual(BreadcrumbPoint.validSpeed(0), 0)
        XCTAssertEqual(BreadcrumbPoint.validSpeed(13.4), 13.4)
    }

    func testResolvedSpeedPrefersStoredGPS() {
        let a = BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0, speed: 10)
        let b = BreadcrumbPoint(lat: 40.01, lon: -74.0, t: 10, speed: 22)
        XCTAssertEqual(DriveTrack.resolvedSpeed(from: a, to: b), 22)
    }

    func testResolvedSpeedFallsBackToDistanceOverTime() {
        // ~1113 m north in 10 s → about 111.3 m/s if no stored speed.
        let a = BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0, speed: nil)
        let b = BreadcrumbPoint(lat: 40.01, lon: -74.0, t: 10, speed: nil)
        let speed = DriveTrack.resolvedSpeed(from: a, to: b)
        XCTAssertNotNil(speed)
        let dist = a.geo.distance(to: b.geo)
        XCTAssertEqual(speed!, dist / 10, accuracy: 0.001)
        // A negative stored speed is treated as missing and also falls back.
        let bad = BreadcrumbPoint(lat: 40.01, lon: -74.0, t: 10, speed: -1)
        XCTAssertEqual(DriveTrack.resolvedSpeed(from: a, to: bad)!, dist / 10, accuracy: 0.001)
    }

    func testResolvedSpeedNilWhenTimeDoesNotAdvance() {
        let a = BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 5, speed: nil)
        let b = BreadcrumbPoint(lat: 40.01, lon: -74.0, t: 5, speed: nil)
        XCTAssertNil(DriveTrack.resolvedSpeed(from: a, to: b))
    }

    func testSpeedBucketsRunSlowToFast() {
        XCTAssertEqual(SpeedBucket.from(mph: 0), .crawl)
        XCTAssertEqual(SpeedBucket.from(mph: 4.9), .crawl)
        XCTAssertEqual(SpeedBucket.from(mph: 5), .slow)
        XCTAssertEqual(SpeedBucket.from(mph: 14.9), .slow)
        XCTAssertEqual(SpeedBucket.from(mph: 15), .moderate)
        XCTAssertEqual(SpeedBucket.from(mph: 30), .steady)
        XCTAssertEqual(SpeedBucket.from(mph: 45), .brisk)
        XCTAssertEqual(SpeedBucket.from(mph: 60), .fast)
        XCTAssertLessThan(SpeedBucket.from(mph: 10), SpeedBucket.from(mph: 50))
        // Faster buckets should not reuse a slower color.
        let crawl = SpeedBucket.crawl.rgb
        let fast = SpeedBucket.fast.rgb
        XCTAssertGreaterThan(fast.g, crawl.g)
    }

    func testHeatmapConstantSpeedIsOneRunAndAStepChangesColor() {
        // 2 m/s ≈ 4.5 mph (crawl); 30 m/s ≈ 67 mph (fast).
        let a = BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0, speed: 2)
        let b = BreadcrumbPoint(lat: 40.001, lon: -74.0, t: 10, speed: 2)
        let c = BreadcrumbPoint(lat: 40.002, lon: -74.0, t: 20, speed: 2)
        let d = BreadcrumbPoint(lat: 40.003, lon: -74.0, t: 30, speed: 30)
        let steady = DriveTrack.heatmap(points: [a, b, c])
        XCTAssertEqual(steady.runs.count, 1)
        XCTAssertGreaterThanOrEqual(steady.vertices.count, 2)
        XCTAssertTrue(steady.hasPath)
        // A near-constant crawl should not span a wide color range.
        let first = steady.vertices.first!.rgb
        let last = steady.vertices.last!.rgb
        XCTAssertTrue(SpeedHeatmap.colorsNearlyEqual(first, last, epsilon: 0.08))

        let stepped = DriveTrack.heatmap(points: [a, b, c, d])
        XCTAssertEqual(stepped.runs.count, 1, "a speed step is still one continuous path")
        XCTAssertGreaterThan(stepped.vertices.first!.rgb.perceptualDistance(to: stepped.vertices.last!.rgb), 0.08)
        let strokes = DriveTrack.heatmapStrokes(points: [a, b, c, d])
        XCTAssertGreaterThanOrEqual(strokes.count, 2)
        XCTAssertEqual(strokes[0].points.last, strokes[1].points.first)
    }

    func testStatsAverageIsDistanceOverTimeAndTopIsMaxResolved() {
        let a = BreadcrumbPoint(lat: 40.0, lon: -74.0, t: 0, speed: 10)
        let b = BreadcrumbPoint(lat: 40.001, lon: -74.0, t: 20, speed: 25)
        let c = BreadcrumbPoint(lat: 40.002, lon: -74.0, t: 40, speed: 15)
        let distance = a.geo.distance(to: b.geo) + b.geo.distance(to: c.geo)
        let stats = DriveTrack.stats(points: [a, b, c], duration: 40, distanceMeters: distance)
        XCTAssertEqual(stats.averageSpeedMps!, distance / 40, accuracy: 0.0001)
        XCTAssertEqual(stats.topSpeedMps, 25)
        XCTAssertEqual(DriveTrack.speedString(metersPerSecond: nil), "–")
        XCTAssertTrue(DriveTrack.speedString(metersPerSecond: 13.4112).hasPrefix("30"))
    }

    func testGhostStandingFormatsDelta() {
        XCTAssertEqual(DriveTrack.standing(duration: 100, ghostEligible: true, thisIsBest: true, otherBest: nil),
                       .firstGhost)
        XCTAssertEqual(DriveTrack.standing(duration: 90, ghostEligible: true, thisIsBest: true, otherBest: 100),
                       .newGhost(delta: -10))
        XCTAssertEqual(DriveTrack.standing(duration: 120, ghostEligible: true, thisIsBest: false, otherBest: 100),
                       .versusGhost(delta: 20))
        XCTAssertEqual(DriveTrack.standing(duration: 90, ghostEligible: false, thisIsBest: false, otherBest: 100),
                       .notCounted)
        XCTAssertEqual(DriveTrack.standingTitle(.firstGhost), "New ghost")
        XCTAssertTrue(DriveTrack.standingDetail(.newGhost(delta: -10)).contains(TimeUtils.signedDeltaString(-10)))
        XCTAssertTrue(DriveTrack.standingDetail(.versusGhost(delta: 20)).contains("behind"))
        XCTAssertTrue(DriveTrack.standingDetail(.newGhost(delta: -10)).contains("ahead"))
    }
}
