import XCTest
@testable import GhostLane

final class MapOrientationTests: XCTestCase {
    private let here = GeoPoint(latitude: 40.0, longitude: -75.0)

    func testDefaultIsNorthUpAndTogglePersistsAsABool() {
        XCTAssertEqual(MapOrientation.storageKey, "ghostlane.mapHeadingUp")
        XCTAssertEqual(MapOrientation(headingUp: false), .northUp)
        XCTAssertEqual(MapOrientation(headingUp: true), .headingUp)
        XCTAssertEqual(MapOrientation.northUp.toggled, .headingUp)
        XCTAssertEqual(MapOrientation.headingUp.toggled, .northUp)
        XCTAssertTrue(MapOrientation.headingUp.isHeadingUp)
    }

    func testLabelsNameTheModeAndTheAction() {
        for mode in MapOrientation.allCases {
            let label = mode.accessibilityLabel
            XCTAssertTrue(label.contains(mode.isHeadingUp ? "heading up. Switch to north up" : "north up. Switch to heading up"), label)
            XCTAssertFalse(mode.accessibilityHint.isEmpty)
            XCTAssertTrue(mode.systemImage.hasPrefix("location.north.line"))
        }
        XCTAssertNotEqual(MapOrientation.northUp.systemImage, MapOrientation.headingUp.systemImage)
    }

    func testNorthUpAlwaysFollowsWithoutHeading() {
        XCTAssertEqual(LiveMapCamera.choose(.northUp, headingAvailable: true, location: here, course: 90,
                                            courseAccuracy: 5, speed: 20),
                       .followUser(followsHeading: false))
    }

    func testHeadingUpUsesTheCompassWhenPresent() {
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: true, location: nil, course: nil,
                                            courseAccuracy: nil, speed: nil),
                       .followUser(followsHeading: true))
    }

    func testNoCompassRotatesByCourseWhileMoving() {
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: here, course: 270,
                                            courseAccuracy: 10, speed: 15),
                       .course(center: here, heading: 270, distance: 1_500))
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: here, course: 45,
                                            courseAccuracy: nil, speed: 3, onFoot: true),
                       .course(center: here, heading: 45, distance: 500))
    }

    func testStoppedOrBadCourseKeepsTheLastHeadingOrFallsBackToNorthUp() {
        // Stopped at a light: keep the previous heading instead of spinning.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: here, course: 10,
                                            courseAccuracy: 5, speed: 0.5, previousHeading: 180),
                       .course(center: here, heading: 180, distance: 1_500))
        // Nothing to go on yet.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: here, course: -1,
                                            courseAccuracy: -1, speed: 10),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: nil, course: 90,
                                            courseAccuracy: 5, speed: 10, previousHeading: 90),
                       .followUser(followsHeading: false))
    }

    func testValidCourse() {
        XCTAssertEqual(LiveMapCamera.validCourse(course: 0, courseAccuracy: 45, speed: 2), 0)
        XCTAssertNil(LiveMapCamera.validCourse(course: 90, courseAccuracy: 46, speed: 10))
        XCTAssertNil(LiveMapCamera.validCourse(course: 360, courseAccuracy: 5, speed: 10))
        XCTAssertNil(LiveMapCamera.validCourse(course: 90, courseAccuracy: 5, speed: nil))
        XCTAssertNil(LiveMapCamera.validCourse(course: nil, courseAccuracy: 5, speed: 10))
    }
}
