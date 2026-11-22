import XCTest
@testable import GhostLane

/// Switching apps during a session (Music and back) must not mark the run "not counted": location keeps running in
/// the background, and eligibility comes from the track (`AwayFixTracker`, `GhostEligibility.backgroundGapBreak`).
final class BackgroundSessionTests: XCTestCase {
    private let driveLimit = ActivityMode.drive.fixProfile.maxImpliedSpeed   // 75 m/s
    private let walkLimit = ActivityMode.walk.fixProfile.maxImpliedSpeed     // 12 m/s

    /// A point `meters` north of a fixed origin at `t` seconds.
    private func p(_ meters: Double, _ t: TimeInterval) -> BreadcrumbPoint {
        BreadcrumbPoint(lat: 41.0 + meters / 111_195, lon: -81.5, t: t)
    }

    // MARK: 30 s in the background with fixes flowing

    func testThirtySecondsInBackgroundWithContinuousFixesCounts() {
        var tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        for i in 1...31 { tracker.noteFix(p(6_000 + Double(i) * 20, 299 + Double(i)), maxImpliedSpeed: driveLimit) }
        XCTAssertNil(tracker.broken)
        XCTAssertEqual(tracker.verdict(at: 330, maxImpliedSpeed: driveLimit), .counts)
        // Finishing while still in the background with fixes flowing: nothing to exclude.
        XCTAssertNil(tracker.closingPause(arrival: 331, lastPoint: p(6_640, 331), maxImpliedSpeed: driveLimit))
        // Parked at a light while away: fixes keep coming at the same spot (no new breadcrumbs), still counts.
        var parked = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        for i in 1...45 { parked.noteFix(p(6_000, 299 + Double(i)), maxImpliedSpeed: driveLimit) }
        XCTAssertEqual(parked.verdict(at: 345, maxImpliedSpeed: driveLimit), .counts)
        XCTAssertTrue(GhostEligibility.isEligible(scenePauses: [], points: track(), arrivalOffset: 900))
    }

    // MARK: 30 s with no fixes but a plausible jump

    func testThirtySecondsWithNoFixesButPlausibleDistanceCounts() {
        // Last fix at 299, back at 330 with no fix in between: open 31 s silence, decided by the next fix.
        var tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        XCTAssertEqual(tracker.verdict(at: 330, maxImpliedSpeed: driveLimit), .pending)
        tracker.returnedAt = 330
        // 31 s, 900 m: 29 m/s (65 mph) is a car.
        XCTAssertNil(GhostEligibility.backgroundGapBreak(from: p(6_000, 299), to: p(6_900, 330), maxImpliedSpeed: driveLimit))
        // The same silence noted in the background (fix arrives while still away) also counts.
        var away = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        away.noteFix(p(6_900, 330), maxImpliedSpeed: driveLimit)
        XCTAssertNil(away.broken)
        XCTAssertEqual(away.verdict(at: 335, maxImpliedSpeed: driveLimit), .counts)
        // At the finish, the final point settles a still-open short silence.
        XCTAssertNil(tracker.closingPause(arrival: 331, lastPoint: p(6_900, 330), maxImpliedSpeed: driveLimit))
    }

    // MARK: A real hole still excludes

    func testImplausibleJumpInAShortSilenceExcludes() {
        // 30 s, 5 km = 167 m/s: no car (and far beyond a walker's 12 m/s).
        let hole = GhostEligibility.backgroundGapBreak(from: p(0, 100), to: p(5_000, 130), maxImpliedSpeed: driveLimit)
        XCTAssertEqual(hole, DrivePause(start: 100, end: 130))
        // A walker: 30 s, 600 m = 20 m/s is beyond the on-foot limit.
        XCTAssertNotNil(GhostEligibility.backgroundGapBreak(from: p(0, 100), to: p(600, 130), maxImpliedSpeed: walkLimit))
        XCTAssertNil(GhostEligibility.backgroundGapBreak(from: p(0, 100), to: p(100, 130), maxImpliedSpeed: walkLimit))
    }

    func testSilenceOverSixtySecondsExcludes() {
        let tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        XCTAssertEqual(tracker.verdict(at: 380, maxImpliedSpeed: driveLimit), .pause(DrivePause(start: 299, end: 380)))
        // Even a plausible 90 s jump is more than the 60 s a background silence may bridge.
        XCTAssertNotNil(GhostEligibility.backgroundGapBreak(from: p(0, 100), to: p(2_000, 190), maxImpliedSpeed: driveLimit))
        // And a fix that arrives in the background after such a silence marks the hole at once.
        var away = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        away.noteFix(p(8_000, 389), maxImpliedSpeed: driveLimit)
        XCTAssertEqual(away.broken, DrivePause(start: 299, end: 389))
        XCTAssertEqual(away.verdict(at: 400, maxImpliedSpeed: driveLimit), .pause(DrivePause(start: 299, end: 389)))
    }

    func testPathBreakingGapStillExcludesEvenWithoutBackground() {
        // gpsGapVerdict is unchanged: 6 minutes and 6 km between fixes is a broken path.
        let a = p(0, 600), b = p(6_000, 960)
        XCTAssertFalse(GhostEligibility.isAutomaticallyEligible(scenePauses: [], points: [a, b], arrivalOffset: 960))
    }

    func testOverFiveMinutesWithNoFixesEndsTheDrive() {
        let tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        XCTAssertEqual(tracker.verdict(at: 300 + 302, maxImpliedSpeed: driveLimit), .end)
        // Five minutes away with fixes flowing is not an end.
        var flowing = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        for i in stride(from: 1.0, through: 400, by: 1) { flowing.noteFix(p(6_000 + i * 25, 299 + i), maxImpliedSpeed: driveLimit) }
        XCTAssertEqual(flowing.verdict(at: 700, maxImpliedSpeed: driveLimit), .counts)
    }

    func testBriefHopIsIgnoredAsBefore() {
        let tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 290))
        XCTAssertEqual(tracker.verdict(at: 310, maxImpliedSpeed: driveLimit), .counts)
    }

    // MARK: Background location only during a session

    func testBackgroundUpdatesOnlyWhileASessionRuns() {
        XCTAssertTrue(LocationAccessPolicy.backgroundUpdates(sessionActive: true))
        XCTAssertFalse(LocationAccessPolicy.backgroundUpdates(sessionActive: false))
        XCTAssertFalse(LocationAccessPolicy.openAppNote.contains("Always"))
    }

    /// A walk or run the user started keeps adding distance after the app goes to the background (screen off
    /// or locked). `AppPresence.background` itself is not a path break; only a GPS hole is.
    func testBackgroundedWalkSessionKeepsAccruingDistance() {
        XCTAssertEqual(AppPresence.background, AppPresence.background)
        let start = p(0, 10)
        var tracker = AwayFixTracker(start: 10, lastFix: start)
        var points = [start]
        // A walk at 2 m/s, one fix per second, for 40 s after the phone is locked: 80 m more distance.
        for i in 1...40 {
            let pt = p(Double(i) * 2, 10 + Double(i))
            points.append(pt)
            tracker.noteFix(pt, maxImpliedSpeed: walkLimit)
        }
        XCTAssertNil(tracker.broken, "locking the phone is not a GPS-path break")
        XCTAssertEqual(tracker.verdict(at: 50, maxImpliedSpeed: walkLimit), .counts)
        XCTAssertTrue(GhostEligibility.isEligible(scenePauses: [], points: points, arrivalOffset: 50))
        var meters = 0.0
        for i in 1..<points.count {
            meters += points[i - 1].geo.distance(to: points[i].geo)
        }
        XCTAssertEqual(meters, 80, accuracy: 1, "a backgrounded walk still accrues the distance walked")
    }

    /// The same rule as a drive, and the same for Walk/Run and Track: background updates (When In Use, with
    /// the blue pill) are on only while the user-started session is active, and they turn off when it ends.
    func testBackgroundUpdatesTurnOffWhenTheSessionEnds() {
        let walkOrTrackRunning = true
        XCTAssertTrue(LocationAccessPolicy.backgroundUpdates(sessionActive: walkOrTrackRunning))
        let sessionEnded = false
        XCTAssertFalse(LocationAccessPolicy.backgroundUpdates(sessionActive: sessionEnded))
        XCTAssertFalse(LocationAccessPolicy.openAppNote.contains("Always"))
    }

    // MARK: Persistence

    func testAwayTrackerSurvivesASnapshotAndOldSnapshotsDecode() throws {
        var state = ActiveDriveState(routeID: UUID(), routeName: "A to B", startedAt: Date(timeIntervalSince1970: 0),
                                     autoStarted: false)
        var tracker = AwayFixTracker(start: 300, lastFix: p(6_000, 299))
        tracker.noteFix(p(6_200, 310), maxImpliedSpeed: driveLimit)
        state.away = tracker
        let back = try JSONDecoder().decode(ActiveDriveState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back.away, tracker)
        let old = """
        {"routeID":"\(UUID().uuidString)","routeName":"Old","startedAt":0,"autoStarted":true}
        """
        XCTAssertNil(try JSONDecoder().decode(ActiveDriveState.self, from: Data(old.utf8)).away)
    }

    private func track() -> [BreadcrumbPoint] {
        stride(from: 0.0, through: 900, by: 10).map { p($0 * 20, $0) }
    }
}
