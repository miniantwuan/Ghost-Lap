import XCTest
@testable import GhostLane

final class MapOrientationTests: XCTestCase {
    private let here = GeoPoint(latitude: 40.0, longitude: -75.0)

    func testStorageKeyIsTheExistingBoolAndTogglesBetweenTwoStates() {
        XCTAssertEqual(MapOrientation.storageKey, "ghostlane.mapHeadingUp")
        XCTAssertEqual(MapOrientation.allCases.count, 2, "north-up and heading-up only")
        XCTAssertEqual(MapOrientation(headingUp: false), .northUp, "missing / false = north-up")
        XCTAssertEqual(MapOrientation(headingUp: true), .headingUp)
        XCTAssertEqual(MapOrientation.northUp.toggled, .headingUp)
        XCTAssertEqual(MapOrientation.headingUp.toggled, .northUp)
        XCTAssertEqual(MapOrientation.northUp.toggled.toggled, .northUp)
        XCTAssertTrue(MapOrientation.headingUp.isHeadingUp)
        XCTAssertFalse(MapOrientation.northUp.isHeadingUp)
    }

    func testDistinctIconPerState() {
        XCTAssertEqual(MapOrientation.northUp.systemImage, "location.north")
        XCTAssertEqual(MapOrientation.headingUp.systemImage, "location.north.line.fill")
        XCTAssertNotEqual(MapOrientation.northUp.systemImage, MapOrientation.headingUp.systemImage)
    }

    func testLabelsNameTheModeAndTheAction() {
        for mode in MapOrientation.allCases {
            let label = mode.accessibilityLabel
            XCTAssertTrue(label.contains(mode.isHeadingUp ? "heading up. Switch to north up" : "north up. Switch to heading up"), label)
            XCTAssertFalse(mode.accessibilityHint.isEmpty)
        }
    }

    func testNorthUpFollowsTheUserWithoutResettingTheCamera() {
        XCTAssertEqual(LiveMapCamera.choose(.northUp, headingAvailable: true, location: here, course: 90,
                                            courseAccuracy: 5, speed: 20),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.northUp, headingAvailable: false, location: here, course: 90,
                                            courseAccuracy: 5, speed: 20, onFoot: true),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.northUp, headingAvailable: true, location: nil, course: nil,
                                            courseAccuracy: nil, speed: nil),
                       .followUser(followsHeading: false), "no fix yet")
    }

    func testToggleKeepsTheCurrentZoomAndStaysOnTheUser() {
        // The on-device bug: heading-up was zoomed in, north-up jumped to a wide default (500 / 1,500 m).
        XCTAssertEqual(LiveMapCamera.preservedDistance(current: 320, onFoot: true), 320)
        XCTAssertEqual(LiveMapCamera.preservedDistance(current: nil, onFoot: true), 500)
        XCTAssertEqual(LiveMapCamera.preservedDistance(current: nil, onFoot: false), 1_500)
        XCTAssertEqual(LiveMapCamera.fallbackCamera(orientation: .northUp, location: here, heading: 90,
                                                    onFoot: true, currentDistance: 320),
                       .north(center: here, distance: 320))
        XCTAssertEqual(LiveMapCamera.fallbackCamera(orientation: .headingUp, location: here, heading: 90,
                                                    onFoot: true, currentDistance: 320),
                       .course(center: here, heading: 90, distance: 320))
        // Course camera (no compass) also keeps the current distance.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, headingAvailable: false, location: here, course: 270,
                                            courseAccuracy: 10, speed: 15, onFoot: true, currentDistance: 320),
                       .course(center: here, heading: 270, distance: 320))
    }

    func testRecenterKeepsTheSavedModeAndReappliesIt() {
        for mode in MapOrientation.allCases {
            for compass in [true, false] {
                let result = LiveMapCamera.recenter(mode, headingAvailable: compass, location: here, course: 90,
                                                    courseAccuracy: 5, speed: 20)
                XCTAssertEqual(result.orientation, mode, "a recenter never switches the orientation")
                XCTAssertEqual(result.camera,
                               LiveMapCamera.choose(mode, headingAvailable: compass, location: here, course: 90,
                                                    courseAccuracy: 5, speed: 20))
            }
        }
        // North-up after a pan follows the user with north up (it does not jump to a free camera).
        let north = LiveMapCamera.recenter(.northUp, headingAvailable: true, location: here, course: 200,
                                           courseAccuracy: 5, speed: 20)
        XCTAssertEqual(north.camera, .followUser(followsHeading: false))
        // A recenter also keeps the current zoom in the course-camera path.
        let walking = LiveMapCamera.recenter(.headingUp, headingAvailable: false, location: here, course: 90,
                                             courseAccuracy: 5, speed: 20, onFoot: true, currentDistance: 320)
        XCTAssertEqual(walking.camera, .course(center: here, heading: 90, distance: 320))
        // Heading-up with a compass goes back to following the heading.
        XCTAssertEqual(LiveMapCamera.recenter(.headingUp, headingAvailable: true, location: here, course: nil,
                                              courseAccuracy: nil, speed: nil).camera,
                       .followUser(followsHeading: true))
    }

    func testFollowCamerasAreNotReappliedOnEveryFix() {
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.northUp, headingAvailable: true))
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.northUp, headingAvailable: false))
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.headingUp, headingAvailable: true))
        XCTAssertTrue(LiveMapCamera.reappliesOnFix(.headingUp, headingAvailable: false),
                      "without a compass the course camera is still hand-driven")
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

    func testShouldRecordDistanceIgnoresFollowJitter() {
        XCTAssertTrue(LiveMapCamera.shouldRecordDistance(previous: nil, new: 1_000))
        XCTAssertFalse(LiveMapCamera.shouldRecordDistance(previous: nil, new: 0))
        XCTAssertFalse(LiveMapCamera.shouldRecordDistance(previous: nil, new: .nan))
        // A following userLocation camera wobbles by a meter or two, not enough to record.
        XCTAssertFalse(LiveMapCamera.shouldRecordDistance(previous: 1_000, new: 1_002))
        XCTAssertFalse(LiveMapCamera.shouldRecordDistance(previous: 1_000, new: 1_004))
        // A real zoom (pinch, or 2% / 5 m) is recorded so a north/heading toggle keeps it.
        XCTAssertTrue(LiveMapCamera.shouldRecordDistance(previous: 1_000, new: 1_020))
        XCTAssertTrue(LiveMapCamera.shouldRecordDistance(previous: 100, new: 106))
        XCTAssertFalse(LiveMapCamera.shouldRecordDistance(previous: 100, new: 104))
    }

    func testShouldRecordCenterIgnoresFollowJitter() {
        let here = GeoPoint(latitude: 40.0, longitude: -75.0)
        XCTAssertTrue(LiveMapCamera.shouldRecordCenter(previous: nil, new: here))
        XCTAssertFalse(LiveMapCamera.shouldRecordCenter(previous: nil,
                                                        new: GeoPoint(latitude: .nan, longitude: -75.0)))
        // A following userLocation camera wobbles by a meter or two, not enough to record.
        XCTAssertFalse(LiveMapCamera.shouldRecordCenter(previous: here, new: here.offset(east: 2, north: 0)))
        XCTAssertFalse(LiveMapCamera.shouldRecordCenter(previous: here, new: here.offset(east: 0, north: 4)))
        // A real pan of more than 5 m is recorded so Drop at center tracks the map.
        XCTAssertTrue(LiveMapCamera.shouldRecordCenter(previous: here, new: here.offset(east: 6, north: 0)))
        XCTAssertTrue(LiveMapCamera.shouldRecordCenter(previous: here, new: here.offset(east: 10, north: 0)))
    }

    func testValidCourse() {
        XCTAssertEqual(LiveMapCamera.validCourse(course: 0, courseAccuracy: 45, speed: 2), 0)
        XCTAssertNil(LiveMapCamera.validCourse(course: 90, courseAccuracy: 46, speed: 10))
        XCTAssertNil(LiveMapCamera.validCourse(course: 360, courseAccuracy: 5, speed: 10))
        XCTAssertNil(LiveMapCamera.validCourse(course: 90, courseAccuracy: 5, speed: nil))
        XCTAssertNil(LiveMapCamera.validCourse(course: nil, courseAccuracy: 5, speed: 10))
    }
}
