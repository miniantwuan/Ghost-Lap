import XCTest
@testable import GhostLane

/// Free drives, a route drive ending somewhere else, and History's move / new route / alternate (RouteFiling).
final class RouteFilingTests: XCTestCase {
    private let home = GeoPoint(latitude: 40.0, longitude: -75.0)
    private let work = GeoPoint(latitude: 40.05, longitude: -75.0)      // ~5.6 km north
    private let gym = GeoPoint(latitude: 40.0, longitude: -74.95)       // ~4.3 km east

    private func route(_ name: String, _ start: GeoPoint, _ end: GeoPoint, radius: Double = 250,
                       track: Bool = false) -> RouteFiling.Candidate {
        RouteFiling.Candidate(id: UUID(), name: name, geometry: RouteGeometry(start: start, end: end, radius: radius),
                              isTrack: track)
    }

    /// A straight run from `a` to `b`, one point per `step` seconds.
    private func run(_ a: GeoPoint, _ b: GeoPoint, duration: Double = 600, step: Double = 10) -> [BreadcrumbPoint] {
        let n = Int(duration / step)
        return (0...n).map { i in
            let f = Double(i) / Double(n)
            return BreadcrumbPoint(lat: a.latitude + (b.latitude - a.latitude) * f,
                                   lon: a.longitude + (b.longitude - a.longitude) * f, t: Double(i) * step)
        }
    }

    private func offset(_ p: GeoPoint, north meters: Double) -> GeoPoint {
        GeoPoint(latitude: p.latitude + meters / 111_320, longitude: p.longitude)
    }

    // MARK: Free drive matching

    func testFreeDriveMatchingStartAndDestinationIsFiledUnderThatRoute() {
        let commute = route("Commute", home, work)
        let outcome = RouteFiling.freeDriveOutcome(points: run(offset(home, north: 80), offset(work, north: -120)),
                                                   routes: [route("Gym", home, gym), commute])
        XCTAssertEqual(outcome, .fileUnder(commute))
    }

    func testFreeDriveUsesTheExistingRadii() {
        let commute = route("Commute", home, work, radius: 250)
        // Start just inside the 250 m start circle, end just inside the 375 m (1.5 x radius) arrival tolerance.
        let inside = RouteFiling.freeDriveOutcome(points: run(offset(home, north: 240), offset(work, north: 360)),
                                                  routes: [commute])
        XCTAssertEqual(inside, .fileUnder(commute))
        // Start outside the start circle: not this route.
        let outsideStart = run(offset(home, north: -300), work)
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: outsideStart, routes: [commute]),
                       .offerNewRoute(start: outsideStart.first!.geo, end: outsideStart.last!.geo))
        // End outside the arrival tolerance.
        let outsideEnd = run(home, offset(work, north: 420))
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: outsideEnd, routes: [commute]),
                       .offerNewRoute(start: outsideEnd.first!.geo, end: outsideEnd.last!.geo))
    }

    func testFreeDriveWithNoMatchOffersANewRouteFromFirstAndLastFix() {
        let points = run(gym, work)
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: points, routes: [route("Commute", home, work)]),
                       .offerNewRoute(start: gym, end: points.last!.geo))
        XCTAssertNil(RouteFiling.freeDriveOutcome(points: [], routes: []))
    }

    func testReverseDirectionDoesNotMatch() {
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: run(work, home), routes: [route("Commute", home, work)]),
                       .offerNewRoute(start: work, end: run(work, home).last!.geo))
    }

    func testTracksAreNeverCandidatesAndTheClosestRouteWins() {
        let track = route("Track", home, work, track: true)
        let far = route("Commute (wide)", offset(home, north: 200), offset(work, north: 200), radius: 400)
        let near = route("Commute", home, work)
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: run(home, work), routes: [track, far, near]), .fileUnder(near))
        XCTAssertEqual(RouteFiling.freeDriveOutcome(points: run(home, work), routes: [track]),
                       .offerNewRoute(start: home, end: run(home, work).last!.geo))
    }

    func testFreeDriveRejects() {
        XCTAssertEqual(RouteFiling.freeDriveReject(duration: 600, points: [], onFoot: false), .noTrack)
        XCTAssertEqual(RouteFiling.freeDriveReject(duration: 10, points: run(home, work, duration: 10, step: 5), onFoot: false), .tooShort)
        XCTAssertEqual(RouteFiling.freeDriveReject(duration: 300, points: run(home, offset(home, north: 150), duration: 300), onFoot: false),
                       .tooLittleDistance)
        XCTAssertNil(RouteFiling.freeDriveReject(duration: 300, points: run(home, offset(home, north: 150), duration: 300), onFoot: true))
        XCTAssertEqual(RouteFiling.freeDriveReject(duration: 30, points: run(home, work, duration: 30), onFoot: false), .impossiblyFast)
        XCTAssertNil(RouteFiling.freeDriveReject(duration: 600, points: run(home, work), onFoot: false))
        for reason in [RouteFiling.FreeDriveReject.noTrack, .tooShort, .tooLittleDistance, .impossiblyFast] {
            XCTAssertTrue(reason.message.hasPrefix("Not saved"))
        }
    }

    // MARK: End mismatch

    func testRouteDriveEndingAtAnotherRoutesDestinationOffersAMove() {
        let commute = route("Commute", home, work)
        let gymRoute = route("Gym", home, gym)
        let points = run(home, gym)
        XCTAssertEqual(RouteFiling.endMismatch(start: points.first!.geo, end: points.last!.geo, currentRouteID: commute.id,
                                               routes: [commute, gymRoute]),
                       .offerMove(to: gymRoute))
    }

    func testRouteDriveEndingNowhereKnownOffersNewRouteOrKeep() {
        let commute = route("Commute", home, work)
        let points = run(home, GeoPoint(latitude: 39.97, longitude: -75.03))
        XCTAssertEqual(RouteFiling.endMismatch(start: points.first!.geo, end: points.last!.geo, currentRouteID: commute.id,
                                               routes: [commute, route("Track", home, points.last!.geo, track: true)]),
                       .offerNewRouteOrKeep)
    }

    func testEndMismatchNeverOffersTheSameRoute() {
        let commute = route("Commute", home, work)
        XCTAssertEqual(RouteFiling.endMismatch(start: home, end: work, currentRouteID: commute.id, routes: [commute]),
                       .offerNewRouteOrKeep)
    }

    // MARK: Move and recompute

    func testMovingAStoppedEarlyRunToTheRouteItReallyDroveCountsThere() {
        let gymGeo = RouteGeometry(start: home, end: gym, radius: 250)
        let filed = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: nil,
                                       route: gymGeo, typicalDuration: nil, usual: [], existing: [])
        XCTAssertTrue(filed.ghostEligible)
        XCTAssertFalse(filed.savedAnyway)
        XCTAssertNil(filed.alternateGroupId)
    }

    func testMovingToARouteItDidNotDriveIsSavedButNotCounted() {
        let commuteGeo = RouteGeometry(start: home, end: work, radius: 250)
        let filed = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: nil,
                                       route: commuteGeo, typicalDuration: nil, usual: [], existing: [])
        XCTAssertFalse(filed.ghostEligible)
        XCTAssertTrue(filed.savedAnyway)
        XCTAssertEqual(NotCountedReason.of(ghostEligible: filed.ghostEligible, savedAnyway: filed.savedAnyway), .stoppedEarly)
    }

    func testAHoleInTheTrackAndTheDriversChoiceSurviveAMove() {
        let gymGeo = RouteGeometry(start: home, end: gym, radius: 250)
        let holed = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: true, countOverride: nil,
                                       route: gymGeo, typicalDuration: nil, usual: [], existing: [])
        XCTAssertFalse(holed.ghostEligible)
        XCTAssertFalse(holed.savedAnyway)
        let declined = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: false,
                                          route: gymGeo, typicalDuration: nil, usual: [], existing: [])
        XCTAssertFalse(declined.ghostEligible)
        let forced = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: true, countOverride: true,
                                        route: gymGeo, typicalDuration: nil, usual: [], existing: [])
        XCTAssertTrue(forced.ghostEligible)
    }

    func testTooFastForTheNewRoutesTypicalTimeIsNotComplete() {
        let gymGeo = RouteGeometry(start: home, end: gym, radius: 250)
        let filed = RouteFiling.refile(points: run(home, gym, duration: 120, step: 5), duration: 120, trackHadHole: false,
                                       countOverride: nil, route: gymGeo, typicalDuration: 1_200, usual: [], existing: [])
        XCTAssertFalse(filed.ghostEligible)
    }

    func testMarkAsAlternateMakesItsOwnGroupWhenNoBranchIsDetected() {
        let gymGeo = RouteGeometry(start: home, end: gym, radius: 250)
        let group = UUID()
        let usual = run(home, gym)
        let filed = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: nil,
                                       route: gymGeo, typicalDuration: nil, usual: usual,
                                       existing: [AlternateRoutes.ExistingBranch(groupId: UUID(), points: usual)],
                                       forceAlternate: true, newGroupID: group)
        XCTAssertEqual(filed.alternateGroupId, group)
        XCTAssertNil(filed.splitMeters)
        // Without forcing, the same run is on the usual path.
        XCTAssertNil(RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: nil,
                                        route: gymGeo, typicalDuration: nil, usual: usual, existing: []).alternateGroupId)
    }

    func testTrackHadHoleIsOnlyThePausedReason() {
        XCTAssertTrue(RouteFiling.trackHadHole(ghostEligible: false, savedAnyway: false, countOverride: nil))
        XCTAssertFalse(RouteFiling.trackHadHole(ghostEligible: false, savedAnyway: true, countOverride: nil))
        XCTAssertFalse(RouteFiling.trackHadHole(ghostEligible: true, savedAnyway: false, countOverride: nil))
        XCTAssertFalse(RouteFiling.trackHadHole(ghostEligible: false, savedAnyway: false, countOverride: false))
    }

    // MARK: Names

    func testSuggestedAndCleanedNames() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 8))!
        XCTAssertEqual(RouteFiling.suggestedName(mode: .drive, date: date, calendar: calendar), "Free drive, Nov 18")
        XCTAssertEqual(RouteFiling.suggestedName(mode: .walk, date: date, calendar: calendar), "Free walk, Nov 18")
        XCTAssertEqual(RouteFiling.cleanName("  Back roads \n", fallback: "x"), "Back roads")
        XCTAssertEqual(RouteFiling.cleanName("   ", fallback: "Free drive, Nov 18"), "Free drive, Nov 18")
        XCTAssertEqual(RouteFiling.cleanName(String(repeating: "a", count: 60), fallback: "x").count, 40)
    }

    // MARK: Free drive state

    func testFreeDriveFlagRoundTripsAndOldSnapshotsAreNotFree() throws {
        var state = ActiveDriveState(routeID: UUID(), routeName: "Free drive", startedAt: Date(timeIntervalSince1970: 0),
                                     autoStarted: false, points: [], distanceMeters: 0, isFreeDrive: true)
        state.distanceMeters = 12
        let decoded = try JSONDecoder().decode(ActiveDriveState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(decoded.isFreeDrive)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        json.removeValue(forKey: "isFreeDrive")
        let old = try JSONDecoder().decode(ActiveDriveState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.isFreeDrive)
    }

    // MARK: A free session must never be "stopped early"

    /// A ~0.2 mi, 4-minute lap around a building (the on-device case): start and end almost together.
    private func buildingLap() -> [BreadcrumbPoint] {
        // 80 m north, east, south, west: ~320 m path, farthest ~113 m, 242 s.
        let n = 80.0
        let corners = [
            home,
            offset(home, north: n),
            GeoPoint(latitude: home.latitude + n / 111_320, longitude: home.longitude + n / 85_000),
            GeoPoint(latitude: home.latitude, longitude: home.longitude + n / 85_000),
            home,
        ]
        var points: [BreadcrumbPoint] = []
        let step = 60.5
        for (i, pair) in zip(corners, corners.dropFirst()).enumerated() {
            let (a, b) = pair
            for k in 0..<4 {
                let f = Double(k) / 4
                points.append(BreadcrumbPoint(lat: a.latitude + (b.latitude - a.latitude) * f,
                                              lon: a.longitude + (b.longitude - a.longitude) * f,
                                              t: (Double(i) * 4 + Double(k)) * (step / 4)))
            }
        }
        points.append(BreadcrumbPoint(lat: home.latitude, lon: home.longitude, t: 242))
        return points
    }

    func testFreeWalkManualStopCounts() {
        let points = buildingLap()
        XCTAssertNil(RouteFiling.freeDriveReject(duration: 242, points: points, onFoot: true),
                     "a 4-minute lap around a building is a real walk")
        XCTAssertTrue(GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 242))
        // Saving it as a new route (start ≈ end, default 250 m radius) used to fail the loop checks
        // and mark the walk "stopped early" / "before the destination". A free session has no destination.
        let geometry = RouteGeometry(start: points.first!.geo, end: points.last!.geo, radius: 250)
        let filed = RouteFiling.refile(points: points, duration: 242, trackHadHole: false, countOverride: nil,
                                       route: geometry, typicalDuration: nil, usual: [], existing: [],
                                       sessionHadDestination: false)
        XCTAssertTrue(filed.ghostEligible)
        XCTAssertFalse(filed.savedAnyway)
        XCTAssertNil(NotCountedReason.of(ghostEligible: filed.ghostEligible, savedAnyway: filed.savedAnyway))
    }

    func testFreeDriveManualStopCounts() {
        let points = run(home, offset(home, north: 800), duration: 180)
        XCTAssertNil(RouteFiling.freeDriveReject(duration: 180, points: points, onFoot: false))
        XCTAssertTrue(GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 180))
        let geometry = RouteGeometry(start: points.first!.geo, end: points.last!.geo, radius: 250)
        let filed = RouteFiling.refile(points: points, duration: 180, trackHadHole: false, countOverride: nil,
                                       route: geometry, typicalDuration: nil, usual: [], existing: [],
                                       sessionHadDestination: false)
        XCTAssertTrue(filed.ghostEligible)
        XCTAssertFalse(filed.savedAnyway)
        XCTAssertNil(NotCountedReason.of(ghostEligible: filed.ghostEligible, savedAnyway: filed.savedAnyway))
    }

    func testTrackSessionManualStopCounts() {
        // Track sessions are saved with ghostEligible true and savedAnyway false (the destination
        // rule does not apply). A complete session is counted.
        XCTAssertNil(NotCountedReason.of(ghostEligible: true, savedAnyway: false))
        let points = run(home, offset(home, north: 400), duration: 90)
        let track = RouteGeometry(start: home, end: home, radius: 250)
        let filed = RouteFiling.refile(points: points, duration: 90, trackHadHole: false, countOverride: nil,
                                       route: track, typicalDuration: nil, usual: [], existing: [],
                                       sessionHadDestination: false)
        XCTAssertTrue(filed.ghostEligible)
        XCTAssertFalse(filed.savedAnyway)
    }

    func testRoutedSessionThatStopsEarlyIsStillNotCounted() {
        // A commute stopped at the gym, not at work: still "stopped early".
        let filed = RouteFiling.refile(points: run(home, gym), duration: 600, trackHadHole: false, countOverride: nil,
                                       route: RouteGeometry(start: home, end: work, radius: 250),
                                       typicalDuration: 600, usual: [], existing: [])
        XCTAssertFalse(filed.ghostEligible)
        XCTAssertTrue(filed.savedAnyway)
        XCTAssertEqual(NotCountedReason.of(ghostEligible: filed.ghostEligible, savedAnyway: filed.savedAnyway),
                       .stoppedEarly)
    }

    func testGPSPathBreakStillFlagsAFreeWalk() {
        let a = BreadcrumbPoint(lat: home.latitude, lon: home.longitude, t: 0)
        // 6 minutes and ~6 km later: a hole in the path, not "stopped early".
        let b = BreadcrumbPoint(lat: home.latitude + 6_000 / 111_320, lon: home.longitude, t: 360)
        XCTAssertTrue(GhostEligibility.hasPathBreakingGap([a, b]))
        let filed = RouteFiling.refile(points: [a, b], duration: 360, trackHadHole: false, countOverride: nil,
                                       route: RouteGeometry(start: a.geo, end: b.geo, radius: 250),
                                       typicalDuration: nil, usual: [], existing: [],
                                       sessionHadDestination: false)
        XCTAssertFalse(filed.ghostEligible)
        XCTAssertFalse(filed.savedAnyway)
        XCTAssertEqual(NotCountedReason.of(ghostEligible: filed.ghostEligible, savedAnyway: filed.savedAnyway),
                       .paused)
    }
}
