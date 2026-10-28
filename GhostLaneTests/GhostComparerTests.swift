import XCTest
@testable import GhostLane

final class GhostComparerTests: XCTestCase {
    /// A straight north-south line, one sample every ~111 m (0.001 degree), one per 10 seconds.
    private func line(count: Int, secondsPerPoint: Double) -> [BreadcrumbPoint] {
        (0..<count).map { BreadcrumbPoint(lat: 40.0 + Double($0) * 0.001, lon: -74.0, t: Double($0) * secondsPerPoint, speed: 11) }
    }

    func testBehindAndAheadOfGhost() throws {
        var ghost = GhostComparer(points: line(count: 100, secondsPerPoint: 10))
        // At sample 50 the ghost had been driving for 500 s. We took 560 s: 60 s behind.
        let behind = try XCTUnwrap(ghost.delta(elapsed: 560, position: GeoPoint(latitude: 40.05, longitude: -74.0)))
        XCTAssertEqual(behind, 60, accuracy: 0.001)
        // At sample 60 (600 s) we have only used 570 s: 30 s ahead.
        let ahead = try XCTUnwrap(ghost.delta(elapsed: 570, position: GeoPoint(latitude: 40.06, longitude: -74.0)))
        XCTAssertEqual(ahead, -30, accuracy: 0.001)
    }

    func testOffRouteReturnsNil() {
        var ghost = GhostComparer(points: line(count: 10, secondsPerPoint: 10))
        XCTAssertNil(ghost.ghostElapsed(near: GeoPoint(latitude: 41.0, longitude: -73.0)))
    }

    func testCursorOnlyMovesForward() throws {
        var ghost = GhostComparer(points: line(count: 100, secondsPerPoint: 10))
        _ = ghost.ghostElapsed(near: GeoPoint(latitude: 40.05, longitude: -74.0))
        XCTAssertEqual(ghost.cursor, 50)
        // A position ~220 m "behind" the cursor (GPS jitter) must not move the cursor backwards.
        let t = try XCTUnwrap(ghost.ghostElapsed(near: GeoPoint(latitude: 40.048, longitude: -74.0)))
        XCTAssertEqual(ghost.cursor, 50)
        XCTAssertEqual(t, 500, accuracy: 0.001)
        // A position far behind the cursor is treated as off route.
        XCTAssertNil(ghost.ghostElapsed(near: GeoPoint(latitude: 40.02, longitude: -74.0)))
    }

    func testBreadcrumbRoundTripAndLength() {
        let pts = line(count: 11, secondsPerPoint: 5)
        let decoded = Breadcrumbs.decode(Breadcrumbs.encode(pts))
        XCTAssertEqual(decoded, pts)
        XCTAssertEqual(Breadcrumbs.length(of: pts), 10 * 111.19, accuracy: 15)
    }

    func testHaversine() {
        let a = GeoPoint(latitude: 40.0, longitude: -74.0)
        let b = GeoPoint(latitude: 40.0, longitude: -73.0)
        // 1 degree of longitude at 40N is about 85.2 km.
        XCTAssertEqual(a.distance(to: b), 85_200, accuracy: 600)
        XCTAssertEqual(a.distance(to: a), 0, accuracy: 0.001)
    }
}
