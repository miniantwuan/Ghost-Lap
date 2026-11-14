import Foundation
import XCTest
@testable import GhostLane

final class GPSQualityTests: XCTestCase {
    private func pts(_ accs: [Double?]) -> [BreadcrumbPoint] {
        accs.enumerated().map { BreadcrumbPoint(lat: 40, lon: -74, t: Double($0.offset), acc: $0.element) }
    }

    func testMedianAccuracy() {
        XCTAssertEqual(GPSQuality.medianAccuracy(pts([5, 30, 8])), 8)
        XCTAssertEqual(GPSQuality.medianAccuracy(pts([4, 6, 12, 40])), 9)
        XCTAssertEqual(GPSQuality.medianAccuracy(pts([nil, 7, nil])), 7)
        XCTAssertNil(GPSQuality.medianAccuracy(pts([nil, nil])))
        XCTAssertNil(GPSQuality.medianAccuracy([]))
    }

    func testLabelOnlyWhenWorseThan10m() {
        XCTAssertNil(GPSQuality.summaryLabel(pts([5, 10, 10])))
        XCTAssertEqual(GPSQuality.summaryLabel(pts([12, 14, 30])), "GPS \u{00B1}14 m")
        XCTAssertEqual(GPSQuality.spokenLabel(pts([12, 14, 30])), "GPS accuracy about 14 meters")
        XCTAssertNil(GPSQuality.summaryLabel(pts([nil])), "older drives have no accuracy and show nothing")
    }

    func testBreadcrumbAccuracyRoundTripsAndOldJSONDecodes() {
        let point = BreadcrumbPoint(lat: 40, lon: -74, t: 3, speed: 12, acc: 6.5)
        XCTAssertEqual(Breadcrumbs.decode(Breadcrumbs.encode([point])), [point])
        let old = Data(#"[{"lat":40,"lon":-74,"t":3,"speed":12}]"#.utf8)
        let decoded = Breadcrumbs.decode(old)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertNil(decoded[0].acc)
    }

    func testActiveDriveKeepsSmoothedTrackInLockstep() {
        let start = Date(timeIntervalSince1970: 0)
        var state = ActiveDriveState(routeID: UUID(), routeName: "R", startedAt: start, autoStarted: false)
        let a = GeoPoint(latitude: 40, longitude: -74)
        state.resetTrack(to: BreadcrumbPoint(lat: a.latitude, lon: a.longitude, t: 0))
        let raw1 = a.offset(east: 6, north: 100)
        let smooth1 = a.offset(east: 0, north: 100)
        XCTAssertTrue(state.appendFix(latitude: raw1.latitude, longitude: raw1.longitude, rawSpeed: 20,
                                      at: start.addingTimeInterval(5), accuracy: 9, smoothedPoint: smooth1))
        XCTAssertEqual(state.points.count, state.smoothed.count)
        XCTAssertEqual(state.points.last?.acc, 9)
        XCTAssertEqual(state.smoothed.last?.t, 5)
        XCTAssertEqual(state.smoothedDistanceMeters, 100, accuracy: 0.5)
        XCTAssertGreaterThan(state.distanceMeters, state.smoothedDistanceMeters)
        XCTAssertEqual(state.drawnPath.last?.geo.distance(to: smooth1) ?? 1, 0, accuracy: 1e-6)
        // A resumed snapshot draws the raw track and keeps the smoothed distance.
        let data = try! JSONEncoder().encode(state)
        let resumed = try! JSONDecoder().decode(ActiveDriveState.self, from: data)
        XCTAssertEqual(resumed.smoothed, resumed.points)
        XCTAssertEqual(resumed.smoothedDistanceMeters, state.smoothedDistanceMeters, accuracy: 1e-9)
    }
}
