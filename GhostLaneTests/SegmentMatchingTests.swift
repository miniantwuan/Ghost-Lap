import XCTest
@testable import GhostLane

final class SegmentMatchingTests: XCTestCase {

    func testSnapLandsOnTheNearestPointOfTheTrack() throws {
        let track = line(count: 11, metersNorth: 100, seconds: 5)
        // A press 30 m east of the midpoint should snap onto the path.
        let mid = track[5].geo
        let press = mid.offset(east: 30, north: 10)
        let snap = try XCTUnwrap(SegmentMatching.snap(press, to: track))
        XCTAssertLessThan(snap.distanceToTrack, 35)
        XCTAssertEqual(snap.point.distance(to: mid), 10, accuracy: 8)
        XCTAssertEqual(snap.elapsed, track[5].t, accuracy: 3)
    }

    func testSnapIgnoresAPressFarFromTheTrack() throws {
        let track = line(count: 6, metersNorth: 80, seconds: 5)
        let far = track[0].geo.offset(east: 400, north: 0)
        XCTAssertNil(SegmentMatching.snap(far, to: track))
    }

    func testSegmentMatchUsesClosestApproachWithin40mAndInterpolatesTime() throws {
        let track = line(count: 21, metersNorth: 50, seconds: 4)   // 1 km, 80 s
        let startPin = track[4].geo.offset(east: 15, north: 0)     // ~200 m along, 15 m off
        let endPin = track[14].geo.offset(east: -10, north: 0)     // ~700 m along
        let pass = try XCTUnwrap(SegmentMatching.match(points: track, start: startPin, end: endPin))
        XCTAssertEqual(pass.startElapsed, track[4].t, accuracy: 2)
        XCTAssertEqual(pass.endElapsed, track[14].t, accuracy: 2)
        XCTAssertEqual(pass.duration, track[14].t - track[4].t, accuracy: 2)
        XCTAssertEqual(pass.distanceMeters, 500, accuracy: 30)
        XCTAssertNotNil(pass.averageSpeedMps)
    }

    func testSegmentIsNotMatchedIfTheTrackMissesAPin() throws {
        let track = line(count: 11, metersNorth: 80, seconds: 5)
        let start = track[2].geo
        let end = track[2].geo.offset(east: 200, north: 0)   // 200 m off the path
        XCTAssertNil(SegmentMatching.match(points: track, start: start, end: end))
    }

    func testSegmentRequiresStartThenEndInOrder() throws {
        let track = line(count: 11, metersNorth: 80, seconds: 5)
        // Pins in reverse: the track hits the "end" first, then the "start".
        XCTAssertNil(SegmentMatching.match(points: track, start: track[8].geo, end: track[2].geo))
    }

    func testRepeatedPassesPickTheFastestTraversal() throws {
        // Out 800 m (slow), back, then out again faster — two start-then-end passes.
        var points: [BreadcrumbPoint] = []
        let origin = GeoPoint(latitude: 41.0, longitude: -81.7)
        // First pass: 80 s to 800 m.
        for i in 0...10 {
            let p = origin.offset(east: 0, north: Double(i) * 80)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * 8, speed: 10))
        }
        // Back to origin (t = 80...160).
        for i in 1...10 {
            let p = origin.offset(east: 0, north: 800 - Double(i) * 80)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: 80 + Double(i) * 8, speed: 10))
        }
        // Second pass, quicker: 40 s to 800 m (t = 160...200).
        for i in 1...10 {
            let p = origin.offset(east: 0, north: Double(i) * 80)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: 160 + Double(i) * 4, speed: 20))
        }
        let start = origin.offset(east: 0, north: 80)
        let end = origin.offset(east: 0, north: 720)
        let pass = try XCTUnwrap(SegmentMatching.match(points: points, start: start, end: end))
        // Fastest is the second pass (~32 s for 640 m at the 4 s cadence), not the first (~64 s).
        XCTAssertEqual(pass.duration, 32, accuracy: 6)
        XCTAssertGreaterThan(pass.startElapsed, 150)
    }

    func testCheckpointSplitAndGhostDelta() throws {
        let drive = line(count: 11, metersNorth: 100, seconds: 10)    // 100 s total
        // Ghost is faster: same path, 6 s per 100 m.
        let ghost = line(count: 11, metersNorth: 100, seconds: 6)
        let pin = drive[5].geo
        let split = SegmentMatching.split(id: UUID(), name: "Hill", pin: pin, drive: drive, ghost: ghost)
        XCTAssertEqual(split.elapsed ?? -1, 50, accuracy: 2)
        XCTAssertEqual(split.ghostElapsed ?? -1, 30, accuracy: 2)
        let delta = try XCTUnwrap(split.delta)
        XCTAssertEqual(delta, 20, accuracy: 3)
        XCTAssertEqual(GhostDeltaStyle.state(delta), .behind)
    }

    func testRankingsSortFastestFirstAndSkipNonMatches() throws {
        let slow = line(count: 11, metersNorth: 100, seconds: 10)
        let fast = line(count: 11, metersNorth: 100, seconds: 6)
        let miss = line(from: GeoPoint(latitude: 42, longitude: -82), count: 5, metersNorth: 100, seconds: 5)
        let start = slow[2].geo
        let end = slow[8].geo
        let ranks = SegmentMatching.rankings(
            start: start, end: end,
            drives: [
                (UUID(), "Work", Date(timeIntervalSince1970: 100), slow),
                (UUID(), "Scenic", Date(timeIntervalSince1970: 200), fast),
                (UUID(), "Elsewhere", Date(timeIntervalSince1970: 300), miss),
            ])
        XCTAssertEqual(ranks.count, 2)
        XCTAssertEqual(ranks[0].routeName, "Scenic")
        XCTAssertEqual(ranks[1].routeName, "Work")
        XCTAssertLessThan(ranks[0].duration, ranks[1].duration)
    }

    func testDefaultNamesSkipTakenNumbers() throws {
        XCTAssertEqual(SegmentMatching.nextSegmentName(existing: []), "Segment 1")
        XCTAssertEqual(SegmentMatching.nextSegmentName(existing: ["Segment 1", "Segment 2", "Hill"]), "Segment 3")
        XCTAssertEqual(CheckpointList.nextName(existing: ["Checkpoint 1"], prefix: "Checkpoint"), "Checkpoint 2")
    }

    func testCheckpointListRoundTripAndEmptyData() throws {
        XCTAssertEqual(CheckpointList.decode(Data()), [])
        let pins = [CheckpointPin(name: "Bridge", point: GeoPoint(latitude: 41, longitude: -81.7))]
        let back = CheckpointList.decode(CheckpointList.encode(pins))
        XCTAssertEqual(back, pins)
    }

    private func line(count: Int, metersNorth: Double, seconds: Double) -> [BreadcrumbPoint] {
        line(from: GeoPoint(latitude: 41.0, longitude: -81.7), count: count, metersNorth: metersNorth, seconds: seconds)
    }

    private func line(from origin: GeoPoint, count: Int, metersNorth: Double, seconds: Double) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            let p = origin.offset(east: 0, north: Double(i) * metersNorth)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * seconds, speed: 15)
        }
    }
}
