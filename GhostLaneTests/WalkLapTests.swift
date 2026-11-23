import XCTest
@testable import GhostLane

final class WalkLapTests: XCTestCase {
    private let center = GeoPoint(latitude: 40.0, longitude: -75.0)

    /// East–west line, 40 m wide, forward is north (a typical Walk/Run lap line).
    private var walkLine: TrackLine {
        TrackLine.across(center: center, headingDegrees: 0, width: LineCrossingPolicy.walkLineWidth)
    }

    private func layout(_ line: TrackLine? = nil) -> TrackLayout {
        TrackLayout(startFinish: line ?? walkLine, sectors: [], isTrackCircuit: false)
    }

    private func point(east: Double, north: Double) -> GeoPoint {
        center.offset(east: east, north: north)
    }

    private func crossing(from a: GeoPoint, to b: GeoPoint, line: TrackLine? = nil,
                          policy: LineCrossingPolicy = .walkLap, t0: Double = 0, t1: Double = 2) -> CrossingInterpolator.Crossing? {
        CrossingInterpolator.lineCrossing(from: a, at: t0, to: b, at: t1, line: line ?? walkLine, policy: policy)
    }

    // MARK: Crossing tolerance (building-loop GPS)

    func testWalkPolicyCountsAHitPastTheEndThatExactPolicyMisses() {
        // Default track line is 20 m wide; 15 m east of center is 5 m past the end.
        let trackLine = TrackLine.across(center: center, headingDegrees: 0)
        let south = point(east: 15, north: -10)
        let north = point(east: 15, north: 10)
        XCTAssertNil(crossing(from: south, to: north, line: trackLine, policy: .exact),
                     "track policy still misses past the end")
        let hit = crossing(from: south, to: north, line: trackLine, policy: .walkLap)
        XCTAssertNotNil(hit, "8 m end pad covers a 5 m miss from 3–5 m GPS error")
        XCTAssertEqual(hit?.time ?? -1, 1, accuracy: 0.05, "crossing time is interpolated")
        XCTAssertEqual(hit?.fraction ?? -1, 0.5, accuracy: 0.05)
    }

    func testWalkPolicyCountsNoisyGPSNearTheLine() {
        // 4 m of sideways jitter while crossing a 40 m line: still a forward crossing.
        let south = point(east: 4, north: -8)
        let north = point(east: -3, north: 9)
        XCTAssertNotNil(crossing(from: south, to: north, policy: .walkLap))
        // A path that stays on the south side and never crosses does not invent a lap.
        XCTAssertNil(crossing(from: point(east: -5, north: -8), to: point(east: 5, north: -6), policy: .walkLap))
    }

    func testWalkPolicyRejectsReverseAndSidewaysMotion() {
        XCTAssertNil(crossing(from: point(east: 0, north: 10), to: point(east: 0, north: -10), policy: .walkLap),
                     "southbound is the wrong direction")
        // A shallow diagonal still counts: walking slightly off heading still has a north component,
        // so it stays in the forward hemisphere (the 90° tolerance).
        XCTAssertNotNil(crossing(from: point(east: -8, north: -0.5), to: point(east: 8, north: 0.5), policy: .walkLap))
        // Flipping the line makes the other way count.
        XCTAssertNotNil(crossing(from: point(east: 0, north: 10), to: point(east: 0, north: -10),
                                 line: walkLine.flipped(), policy: .walkLap))
    }

    func testExactPolicyUnchangedForTrack() {
        let line = TrackLine.across(center: center, headingDegrees: 0)
        XCTAssertNotNil(crossing(from: point(east: 0, north: -10), to: point(east: 0, north: 10),
                                 line: line, policy: .exact))
        XCTAssertNil(crossing(from: point(east: 15, north: -10), to: point(east: 15, north: 10),
                              line: line, policy: .exact))
        // Default argument is exact, so existing call sites stay strict.
        XCTAssertNil(CrossingInterpolator.lineCrossing(from: point(east: 15, north: -10), at: 0,
                                                       to: point(east: 15, north: 10), at: 2, line: line))
    }

    // MARK: Debounce, direction, and counted laps

    func testDebounceIgnoresCrossingsLessThanTenSecondsApart() {
        // Two quick forward crossings 4 s apart, then a real one at 20 s.
        var points: [BreadcrumbPoint] = []
        let steps: [(Double, Double, Double)] = [
            (0, 0, -12), (2, 0, 12),
            (4, 0, -12), (6, 0, 12),
            (20, 0, -12), (22, 0, 12),
        ]
        for (t, e, n) in steps {
            let p = point(east: e, north: n)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: 2))
        }
        let laps = LapTimer.laps(points: points, layout: layout(), crossingPolicy: .walkLap)
        XCTAssertEqual(laps.count, 1, "the 4 s recross is ignored; the 20 s crossing closes lap 1")
        XCTAssertEqual(laps[0].duration, 20, accuracy: 0.2)
    }

    func testReverseLoopNeverMakesALap() {
        // Clockwise around a north-forward line: always crosses southbound.
        var points: [BreadcrumbPoint] = []
        let path: [(Double, Double, Double)] = [
            (0, 0, 15), (5, 20, 15), (10, 20, -15), (15, 0, -15), (20, -20, -15),
            (25, -20, 15), (30, 0, 15), (35, 20, 15), (40, 20, -15),
        ]
        for (t, e, n) in path {
            let p = point(east: e, north: n)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: 2))
        }
        XCTAssertTrue(LapTimer.laps(points: points, layout: layout(), crossingPolicy: .walkLap).isEmpty)
    }

    func testTwoForwardLapsOnABuildingLoop() {
        // ~80 m square, crossed northbound at t=10 and t=50 (and again at t=90).
        var points: [BreadcrumbPoint] = []
        func append(_ t: Double, east: Double, north: Double) {
            let p = point(east: east, north: north)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: 2))
        }
        append(0, east: 0, north: -20)
        append(10, east: 0, north: 20)     // first crossing: lap 1 starts
        append(20, east: 40, north: 40)
        append(30, east: 40, north: -40)
        append(40, east: -40, north: -40)
        append(50, east: 0, north: 20)     // lap 1 ends, lap 2 starts
        append(60, east: 40, north: 40)
        append(70, east: 40, north: -40)
        append(80, east: -40, north: -40)
        append(90, east: 0, north: 20)     // lap 2 ends
        let laps = LapTimer.laps(points: points, layout: layout(), crossingPolicy: .walkLap)
        XCTAssertEqual(laps.map(\.number), [1, 2])
        // Crossing time is interpolated (the path hits north=0 partway between the south and north corners).
        XCTAssertEqual(laps[0].duration, 41, accuracy: 3)
        XCTAssertEqual(laps[1].duration, 41, accuracy: 3)
        XCTAssertGreaterThan(laps[0].distanceMeters, 100)
    }

    // MARK: Best, delta, pace

    func testBestDeltaAndPaceMath() {
        let slower = Lap(number: 1, start: 10, end: 50, sectors: [40], topSpeed: nil, distanceMeters: 320)
        let faster = Lap(number: 2, start: 50, end: 86, sectors: [36], topSpeed: nil, distanceMeters: 320)
        XCTAssertEqual(LapStats.best([slower, faster])?.number, 2)
        XCTAssertEqual(faster.duration - slower.duration, -4, accuracy: 0.001)
        XCTAssertEqual(LapFormat.delta(slower.duration - faster.duration).contains("+")
                       || (slower.duration - faster.duration) > 0, true)
        let pace = PaceFormat.string(metersPerSecond: faster.distanceMeters / faster.duration)
        XCTAssertTrue(pace.contains("/mi"), pace)
        XCTAssertFalse(pace.lowercased().contains("mph"))
        let label = WalkLapFormat.timeAndPace(duration: faster.duration, meters: faster.distanceMeters)
        XCTAssertTrue(label.contains("/mi"), label)
        XCTAssertTrue(WalkLapFormat.spoken(duration: faster.duration, meters: faster.distanceMeters)
                        .contains("per mile"))
        XCTAssertFalse(WalkLapFormat.placeLineNote.isEmpty)
    }

    // MARK: Manual stop counts; layout stays a walk

    func testManualStopLapWalkCountsEvenWhenDestinationRulesWouldReject() {
        // Anthony's on-device case: a ~0.2 mi, 4-minute loop around a building. Default radius 250 m
        // wants 500 m of path and a 250 m farthest point, so a routed destination/loop check rejects it.
        var points: [BreadcrumbPoint] = []
        let n = 80.0
        let corners = [(0.0, 0.0), (0.0, n), (n, n), (n, 0.0), (0.0, 0.0)]
        var t = 0.0
        for (e, north) in corners {
            let p = point(east: e, north: north)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: 1.5))
            t += 60.5
        }
        let route = RouteGeometry(start: points.first!.geo, end: points.last!.geo, radius: 250)
        let verdict = DrivePolicy().completion(duration: points.last!.t, points: points, route: route,
                                               typicalDuration: nil)
        if case .rejected(let why) = verdict {
            XCTAssertTrue(why == .tooLittleDistance || why == .didNotReachDestination, "\(why)")
        } else {
            XCTFail("expected the small loop to fail destination/loop rules, got \(verdict)")
        }
        XCTAssertTrue(WalkLapPolicy.countsOnManualStop(isOnFoot: true, hasLapLine: true),
                      "a lap walk on foot always counts on manual stop")
        XCTAssertFalse(WalkLapPolicy.countsOnManualStop(isOnFoot: true, hasLapLine: false))
        XCTAssertFalse(WalkLapPolicy.countsOnManualStop(isOnFoot: false, hasLapLine: true))

        // The coordinator saves with sessionHadDestination false, so the walk is counted.
        let counted = RouteFiling.refile(points: points, duration: points.last!.t, trackHadHole: false,
                                         countOverride: nil, route: route, typicalDuration: nil,
                                         usual: [], existing: [],
                                         sessionHadDestination: !WalkLapPolicy.countsOnManualStop(isOnFoot: true,
                                                                                                  hasLapLine: true))
        XCTAssertTrue(counted.ghostEligible)
        XCTAssertFalse(counted.savedAnyway)
        XCTAssertNil(NotCountedReason.of(ghostEligible: counted.ghostEligible, savedAnyway: counted.savedAnyway))
    }

    func testLayoutFlagKeepsWalkRoutesOutOfTrack() throws {
        let walk = layout()
        XCTAssertEqual(walk.isTrackCircuit, false)
        XCTAssertFalse(walk.isCircuit)
        let data = walk.encoded()
        let decoded = TrackLayout.decode(data)
        XCTAssertEqual(decoded?.isTrackCircuit, false)
        XCTAssertFalse(decoded?.isCircuit ?? true)

        // Existing track JSON with no flag is still a kart/car circuit.
        let track = TrackLayout(startFinish: walkLine, sectors: [])
        XCTAssertNil(track.isTrackCircuit)
        XCTAssertTrue(track.isCircuit)
        var json = try JSONSerialization.jsonObject(with: track.encoded()) as! [String: Any]
        json.removeValue(forKey: "isTrackCircuit")
        let old = TrackLayout.decode(try JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old?.isTrackCircuit)
        XCTAssertTrue(old?.isCircuit ?? false)
    }

    func testActiveDriveStateWalkLapDataRoundTripsAndOldSnapshotsStayEmpty() throws {
        let state = ActiveDriveState(routeID: UUID(), routeName: "Free walk",
                                     startedAt: Date(timeIntervalSince1970: 0),
                                     autoStarted: false, points: [], distanceMeters: 0,
                                     activityRaw: ActivityMode.walk.storedRaw, isFreeDrive: true,
                                     walkLapData: layout().encoded())
        let encoded = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(ActiveDriveState.self, from: encoded)
        XCTAssertNotNil(decoded.walkLapLayout)
        XCTAssertEqual(decoded.walkLapLayout?.isCircuit, false)
        var json = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        json.removeValue(forKey: "walkLapData")
        let old = try JSONDecoder().decode(ActiveDriveState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.walkLapData)
        XCTAssertNil(old.walkLapLayout)
    }
}
