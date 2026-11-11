import XCTest
@testable import GhostLane

/// Route UX streamlining after 8becd4a (docs/testflight-fixes-2.md).
final class TestFlightFixes2Tests: XCTestCase {
    private let home = GeoPoint(latitude: 40.0, longitude: -74.0)
    private let work = GeoPoint(latitude: 40.1, longitude: -74.0)
    private let other = GeoPoint(latitude: 41.0, longitude: -74.0)

    private func candidate(_ id: UUID, start: GeoPoint) -> RouteAutoSelect.Candidate {
        RouteAutoSelect.Candidate(id: id, start: start)
    }

    func testNoRoutesReturnsNil() {
        XCTAssertNil(RouteAutoSelect.selectedID(routes: [], currentLocation: home,
                                                currentSelection: nil, userPickedManually: false))
        XCTAssertNil(RouteAutoSelect.selectedID(routes: [], currentLocation: home,
                                                currentSelection: UUID(), userPickedManually: true))
    }

    func testNoLocationFallsBackToCurrentOrFirst() {
        let a = UUID(), b = UUID()
        let routes = [candidate(a, start: home), candidate(b, start: work)]
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: nil,
                                                  currentSelection: nil, userPickedManually: false), a)
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: nil,
                                                  currentSelection: b, userPickedManually: false), b)
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: nil,
                                                  currentSelection: UUID(), userPickedManually: false), a)
    }

    func testNearestStartIsSelected() {
        let a = UUID(), b = UUID()
        let routes = [candidate(a, start: home), candidate(b, start: work)]
        // Standing near work.
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: work,
                                                  currentSelection: a, userPickedManually: false), b)
        // Standing near home.
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: home,
                                                  currentSelection: b, userPickedManually: false), a)
    }

    func testTieKeepsCurrentIfItIsNearestOtherwiseFirst() {
        let a = UUID(), b = UUID()
        // Both start at the same place, so they are a tie.
        let routes = [candidate(a, start: home), candidate(b, start: home)]
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: home,
                                                  currentSelection: b, userPickedManually: false), b)
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: home,
                                                  currentSelection: nil, userPickedManually: false), a)
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: home,
                                                  currentSelection: UUID(), userPickedManually: false), a)
    }

    func testManualOverrideIsNotFought() {
        let a = UUID(), b = UUID()
        let routes = [candidate(a, start: home), candidate(b, start: work)]
        // Near home, but the user tapped work.
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: home,
                                                  currentSelection: b, userPickedManually: true), b)
        // Near a third place: still keep the tap.
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: other,
                                                  currentSelection: b, userPickedManually: true), b)
    }

    func testManualPickOfADeletedRouteFallsThrough() {
        let a = UUID(), b = UUID(), gone = UUID()
        let routes = [candidate(a, start: home), candidate(b, start: work)]
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: work,
                                                  currentSelection: gone, userPickedManually: true), b)
        XCTAssertEqual(RouteAutoSelect.selectedID(routes: routes, currentLocation: nil,
                                                  currentSelection: gone, userPickedManually: true), a)
    }

    func testMedianDrivenDistanceIgnoresZerosAndStraightLineGuesses() {
        XCTAssertNil(RouteDistance.medianMeters([]))
        XCTAssertNil(RouteDistance.medianMeters([0, -1]))
        XCTAssertEqual(RouteDistance.medianMeters([1_000, 3_000, 2_000]), 2_000)
        XCTAssertEqual(RouteDistance.medianMeters([1_000, 3_000]), 2_000)
        XCTAssertEqual(RouteDistance.medianMeters([4_000]), 4_000)
        XCTAssertTrue(RouteDistance.milesString(1609.344).hasPrefix("1.0"))
        XCTAssertFalse(RouteDistance.milesString(1609.344).localizedCaseInsensitiveContains("straight"))
    }

    func testSearchPrivacyShortNoteIsOneLine() {
        XCTAssertTrue(SearchPrivacy.shortNote.contains("not your exact position"))
        XCTAssertFalse(SearchPrivacy.shortNote.contains("\n"))
        XCTAssertTrue(SearchPrivacy.note.contains("tiles from Apple"))
    }
}
