import XCTest
@testable import GhostLane

/// TestFlight build 9dd9722 follow-ups (docs/testflight-fixes-1.md).
final class TestFlightFixes1Tests: XCTestCase {

    // MARK: Item 1 — launch must not wait on an untrustworthy protected-data flag

    func testUnlockedPhoneDuringAppInitOpensImmediately() {
        // The 9dd9722 bug: flag reads false before the scene is active, on an already-unlocked phone.
        XCTAssertEqual(LaunchStorePolicy.decision(protectedDataAvailable: false, sceneIsActive: false),
                       .openImmediately)
        XCTAssertEqual(LaunchStorePolicy.statusMessage(protectedDataAvailable: false, sceneIsActive: false),
                       LaunchStorePolicy.startingMessage)
        XCTAssertFalse(LaunchStorePolicy.statusMessage(protectedDataAvailable: false, sceneIsActive: false)
            .localizedCaseInsensitiveContains("unlock"))
    }

    func testAvailableProtectedDataAlwaysOpensImmediately() {
        XCTAssertEqual(LaunchStorePolicy.decision(protectedDataAvailable: true, sceneIsActive: false),
                       .openImmediately)
        XCTAssertEqual(LaunchStorePolicy.decision(protectedDataAvailable: true, sceneIsActive: true),
                       .openImmediately)
        XCTAssertEqual(LaunchStorePolicy.statusMessage(protectedDataAvailable: true, sceneIsActive: true),
                       LaunchStorePolicy.startingMessage)
    }

    func testActiveSceneWithUnavailableDataWaitsRatherThanBlockingOnAGuess() {
        XCTAssertEqual(LaunchStorePolicy.decision(protectedDataAvailable: false, sceneIsActive: true),
                       .waitForProtectedData)
        XCTAssertEqual(LaunchStorePolicy.statusMessage(protectedDataAvailable: false, sceneIsActive: true),
                       LaunchStorePolicy.waitingForUnlockMessage)
    }

    func testFailedOpenRetriesInsteadOfInMemoryFallbackWhileDataIsUnavailable() {
        XCTAssertTrue(LaunchStorePolicy.shouldRetryRatherThanFallback(protectedDataAvailable: false))
        XCTAssertFalse(LaunchStorePolicy.shouldRetryRatherThanFallback(protectedDataAvailable: true))
    }

    // MARK: Item 2 — request When In Use once when status is notDetermined

    func testFirstLaunchRequestsWhenInUseOnlyIfNotDetermined() {
        XCTAssertTrue(LocationAccessPolicy.shouldRequestOnLaunch(.notDetermined))
        XCTAssertFalse(LocationAccessPolicy.shouldRequestOnLaunch(.denied))
        XCTAssertFalse(LocationAccessPolicy.shouldRequestOnLaunch(.restricted))
        XCTAssertFalse(LocationAccessPolicy.shouldRequestOnLaunch(.whenInUse))
        XCTAssertFalse(LocationAccessPolicy.shouldRequestOnLaunch(.always))
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.notDetermined), .requestWhenInUse)
    }

    // MARK: Item 4 — editing a route does not rewrite history

    func testSmallEndpointNudgeIsNotASignificantMove() {
        let start = GeoPoint(latitude: 40.0, longitude: -74.0)
        let end = GeoPoint(latitude: 40.1, longitude: -74.0)
        // ~111 m north of the start.
        let nudged = GeoPoint(latitude: 40.001, longitude: -74.0)
        XCTAssertFalse(RouteEditPolicy.endpointsMovedSignificantly(oldStart: start, oldEnd: end,
                                                                   newStart: nudged, newEnd: end))
        XCTAssertLessThan(start.distance(to: nudged), RouteEditPolicy.significantMoveMeters)
    }

    func testKilometreMoveOfStartOrDestinationIsSignificant() {
        let start = GeoPoint(latitude: 40.0, longitude: -74.0)
        let end = GeoPoint(latitude: 40.1, longitude: -74.0)
        // ~1.1 km north of the start.
        let far = GeoPoint(latitude: 40.01, longitude: -74.0)
        XCTAssertTrue(RouteEditPolicy.endpointsMovedSignificantly(oldStart: start, oldEnd: end,
                                                                  newStart: far, newEnd: end))
        XCTAssertTrue(RouteEditPolicy.endpointsMovedSignificantly(oldStart: start, oldEnd: end,
                                                                  newStart: start, newEnd: far))
        XCTAssertGreaterThan(start.distance(to: far), RouteEditPolicy.significantMoveMeters)
    }

    func testHistoryNoteExplainsPastDrivesStay() {
        XCTAssertTrue(RouteEditPolicy.historyNote(for: .drive).localizedCaseInsensitiveContains("past drives"))
        XCTAssertTrue(RouteEditPolicy.historyNote(for: .drive).localizedCaseInsensitiveContains("keep their times"))
        XCTAssertTrue(RouteEditPolicy.historyNote(for: .drive).localizedCaseInsensitiveContains("not deleted"))
    }
}
