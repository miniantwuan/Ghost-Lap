import XCTest
@testable import GhostLane

/// Pre-submit security hardening: a revoked location permission or a denied error mid-session drops the
/// background-location flags and stops updates (`LocationAccessPolicy.lossAction`, `backgroundUpdates`).
final class LocationLossTests: XCTestCase {
    func testRevokedPermissionStopsUpdates() {
        XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: false, errorCode: nil), .stopUpdates)
    }

    func testDeniedErrorStopsUpdatesEvenIfTheStatusLooksAuthorized() {
        XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: true, errorCode: 1), .stopUpdates)
        XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: false, errorCode: 1), .stopUpdates)
        XCTAssertEqual(LocationAccessPolicy.deniedErrorCode, 1)
    }

    func testAnyErrorWhileUnauthorizedStopsUpdates() {
        for code in [0, 2, 6, 7, 99] {
            XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: false, errorCode: code), .stopUpdates, "\(code)")
        }
    }

    func testTemporaryErrorsWhileAuthorizedKeepTiming() {
        // locationUnknown, network, region-monitoring delays and other errors do not end a drive's GPS.
        for code in [0, 2, 6, 7, 5, -1] {
            XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: true, errorCode: code), .keepRunning, "\(code)")
        }
        XCTAssertEqual(LocationAccessPolicy.lossAction(authorized: true, errorCode: nil), .keepRunning)
    }

    func testBackgroundFlagsNeedASessionAndPermission() {
        XCTAssertTrue(LocationAccessPolicy.backgroundUpdates(sessionActive: true, authorized: true))
        XCTAssertFalse(LocationAccessPolicy.backgroundUpdates(sessionActive: true, authorized: false))
        XCTAssertFalse(LocationAccessPolicy.backgroundUpdates(sessionActive: false, authorized: true))
        XCTAssertFalse(LocationAccessPolicy.backgroundUpdates(sessionActive: false, authorized: false))
    }
}
