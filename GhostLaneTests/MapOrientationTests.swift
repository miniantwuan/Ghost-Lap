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
        XCTAssertEqual(MapOrientation.accessibilityLabel, "Map orientation")
        XCTAssertEqual(MapOrientation.northUp.accessibilityLabel, "Map orientation")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityLabel, "Map orientation")
        XCTAssertEqual(MapOrientation.northUp.accessibilityValue, "North up")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityValue, "Follow")
        XCTAssertEqual(MapOrientation.northUp.modeName, "North up")
        XCTAssertEqual(MapOrientation.headingUp.modeName, "Follow")
        XCTAssertEqual(MapOrientation.northUp.accessibilityHint, "Switches to Follow, so the map turns with you")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityHint, "Switches to North up")
        for mode in MapOrientation.allCases {
            let spoken = [mode.accessibilityLabel, mode.accessibilityValue, mode.accessibilityHint, mode.modeName]
                .joined(separator: " ")
            XCTAssertFalse(spoken.lowercased().contains("heading up"),
                           "VoiceOver and Settings must say Follow, not heading up: \(spoken)")
        }
    }

    func testTheButtonOnlyEverShowsNorthUpOrFollow() {
        // No third, paused look: the value, icon and hint are the mode's own.
        XCTAssertEqual(MapOrientation.headingUp.accessibilityValue, "Follow")
        XCTAssertEqual(MapOrientation.northUp.accessibilityValue, "North up")
        XCTAssertEqual(MapOrientation.headingUp.systemImage, "location.north.line.fill")
        XCTAssertEqual(MapOrientation.northUp.systemImage, "location.north")
        XCTAssertEqual(MapOrientation.followPausedAnnouncement, "Map stopped following you")
    }

    func testEachSessionStartsInTheSettingsDefaultAndTheButtonOnlyChangesThisSession() {
        XCTAssertEqual(MapOrientation.live(settingsDefault: false, sessionChoice: nil), .northUp)
        XCTAssertEqual(MapOrientation.live(settingsDefault: true, sessionChoice: nil), .headingUp)
        XCTAssertEqual(MapOrientation.live(settingsDefault: false, sessionChoice: .headingUp), .headingUp)
        XCTAssertEqual(MapOrientation.live(settingsDefault: true, sessionChoice: .northUp), .northUp)
        // A tap always switches, and two taps come back.
        for mode in MapOrientation.allCases {
            XCTAssertNotEqual(mode.toggled, mode)
            XCTAssertEqual(mode.toggled.toggled, mode)
        }
    }

    func testNorthUpFollowsTheUserWithoutResettingTheCamera() {
        XCTAssertEqual(LiveMapCamera.choose(.northUp, location: here, course: 90,
                                            courseAccuracy: 5, speed: 20),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.northUp, location: here, course: 90,
                                            courseAccuracy: 5, speed: 20, onFoot: true),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.northUp, location: nil, course: nil,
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
        // The Follow course camera also keeps the current distance.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: 270,
                                            courseAccuracy: 10, speed: 15, onFoot: true, currentDistance: 320),
                       .course(center: here, heading: 270, distance: 320))
    }

    func testRecenterKeepsTheSavedModeAndReappliesIt() {
        for mode in MapOrientation.allCases {
            let result = LiveMapCamera.recenter(mode, location: here, course: 90,
                                                courseAccuracy: 5, speed: 20)
            XCTAssertEqual(result.orientation, mode, "a recenter never switches the orientation")
            XCTAssertEqual(result.camera,
                           LiveMapCamera.choose(mode, location: here, course: 90,
                                                courseAccuracy: 5, speed: 20))
        }
        // North-up after a pan follows the user with north up (it does not jump to a free camera).
        let north = LiveMapCamera.recenter(.northUp, location: here, course: 200,
                                           courseAccuracy: 5, speed: 20)
        XCTAssertEqual(north.camera, .followUser(followsHeading: false))
        // A recenter also keeps the current zoom in the course-camera path.
        let walking = LiveMapCamera.recenter(.headingUp, location: here, course: 90,
                                             courseAccuracy: 5, speed: 20, onFoot: true, currentDistance: 320)
        XCTAssertEqual(walking.camera, .course(center: here, heading: 90, distance: 320))
        // Follow with no direction yet (parked) follows the user north up until the car moves.
        XCTAssertEqual(LiveMapCamera.recenter(.headingUp, location: here, course: nil,
                                              courseAccuracy: nil, speed: nil).camera,
                       .followUser(followsHeading: false))
    }

    func testOnlyAMovingFollowCameraIsReappliedOnEveryFix() {
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.northUp, hasCourse: true))
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.northUp, hasCourse: false))
        XCTAssertTrue(LiveMapCamera.reappliesOnFix(.headingUp, hasCourse: true),
                      "Follow turns the map by hand with the direction of travel")
        XCTAssertFalse(LiveMapCamera.reappliesOnFix(.headingUp, hasCourse: false),
                       "before the car moves there is nothing to turn to")
    }

    func testFollowNeverUsesTheCompass() {
        // Moving: the map turns with the GPS course, never `userLocation(followsHeading: true)`.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: 120,
                                            courseAccuracy: 5, speed: 25),
                       .course(center: here, heading: 120, distance: 1_500))
        for mode in MapOrientation.allCases {
            for speed in [0.0, 1.0, 5.0, 30.0] {
                XCTAssertNotEqual(LiveMapCamera.choose(mode, location: here, course: 90, courseAccuracy: 5,
                                                       speed: speed, previousHeading: nil),
                                  .followUser(followsHeading: true))
            }
        }
    }

    func testTurnsGlideAndOnlyAReversalJumps() {
        XCTAssertFalse(LiveMapCamera.animatesCourseStep(previousHeading: nil, newHeading: 90),
                       "the first heading is set at once")
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 90, newHeading: 100))
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 355, newHeading: 10),
                      "a 15 degree turn across north is small")
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 10, newHeading: 355))
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 0, newHeading: 45))
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 0, newHeading: 46),
                      "Dec 15: a corner that turns more than 45 degrees between fixes glides instead of snapping")
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 0, newHeading: 90), "a right-angle corner")
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 90, newHeading: 0))
        XCTAssertTrue(LiveMapCamera.animatesCourseStep(previousHeading: 0, newHeading: 150))
        XCTAssertFalse(LiveMapCamera.animatesCourseStep(previousHeading: 0, newHeading: 151))
        XCTAssertFalse(LiveMapCamera.animatesCourseStep(previousHeading: 90, newHeading: 270), "a U-turn jumps")
        XCTAssertFalse(LiveMapCamera.animatesCourseStep(previousHeading: .nan, newHeading: 10))
    }

    func testFollowRotatesByCourseWhileMoving() {
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: 270,
                                            courseAccuracy: 10, speed: 15),
                       .course(center: here, heading: 270, distance: 1_500))
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: 45,
                                            courseAccuracy: nil, speed: 3, onFoot: true),
                       .course(center: here, heading: 45, distance: 500))
    }

    func testStoppedOrBadCourseKeepsTheLastHeadingOrFallsBackToNorthUp() {
        // Stopped at a light: keep the previous heading instead of spinning.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: 10,
                                            courseAccuracy: 5, speed: 0.5, previousHeading: 180),
                       .course(center: here, heading: 180, distance: 1_500))
        // Nothing to go on yet.
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: here, course: -1,
                                            courseAccuracy: -1, speed: 10),
                       .followUser(followsHeading: false))
        XCTAssertEqual(LiveMapCamera.choose(.headingUp, location: nil, course: 90,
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

    func testBadgeAndValueNameFollowAndNorthUp() {
        XCTAssertEqual(MapOrientation.northUp.badge, "N")
        XCTAssertEqual(MapOrientation.headingUp.badge, "F")
        XCTAssertEqual(MapOrientation.northUp.accessibilityValue, "North up")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityValue, "Follow")
        XCTAssertNotEqual(MapOrientation.northUp.badge, MapOrientation.headingUp.badge)
    }

    func testSwitchingToNorthUpResetsHeadingToZero() {
        // Leftover Follow rotation must not stick: the north-up fallback is always heading 0.
        let reset = LiveMapCamera.fallbackCamera(orientation: .northUp, location: here, heading: 275,
                                                 onFoot: false, currentDistance: 1_200)
        XCTAssertEqual(reset, .north(center: here, distance: 1_200))
        if case .north = reset {} else { XCTFail("north-up fallback must be a heading-0 north camera") }
        XCTAssertEqual(LiveMapCamera.choose(.northUp, location: here, course: 275,
                                            courseAccuracy: 5, speed: 20),
                       .followUser(followsHeading: false))
    }

    func testManualPanPausesFollowUntilRecenterOrSessionStart() {
        let panned = here.offset(east: 200, north: 0)
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: true, cameraCenter: panned, vehicle: here),
                       "a camera we just wrote must not pause follow")
        XCTAssertTrue(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: panned, vehicle: here),
                      "a user pan well away from the vehicle pauses follow")
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: false, cameraCenter: panned, vehicle: here,
                                                       isGestureEnd: false),
                       "mid-drag and animated frames must not pause follow (C1 / C2)")
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: true, cameraCenter: panned, vehicle: here,
                                                       isGestureEnd: true),
                       "an onEnd after a programmatic write must not pause")
        XCTAssertFalse(LiveMapCamera.shouldPauseFollow(programmatic: false,
                                                       cameraCenter: here.offset(east: 10, north: 0),
                                                       vehicle: here),
                       "follow jitter under the slack does not pause")
        XCTAssertFalse(LiveMapCamera.vehicleOffCamera(center: here, vehicle: here))
        XCTAssertTrue(LiveMapCamera.vehicleOffCamera(center: here, vehicle: panned))
        // While paused, location ticks do not move the camera (the car may leave a panned view).
        XCTAssertFalse(LiveMapCamera.shouldUpdateCamera(followPaused: true, reappliesOnFix: true,
                                                        vehicleOffCamera: true))
        // Auto-start / orientation button clear the pause, then a vehicle that has driven off
        // the start-point camera is followed even in north-up (which does not re-apply every fix).
        XCTAssertTrue(LiveMapCamera.shouldUpdateCamera(followPaused: false, reappliesOnFix: false,
                                                       vehicleOffCamera: true),
                      "auto-start must recenter when the vehicle has left the camera")
        XCTAssertFalse(LiveMapCamera.shouldUpdateCamera(followPaused: false, reappliesOnFix: false,
                                                        vehicleOffCamera: false),
                       "north-up follow is not rewritten on every fix")
        XCTAssertTrue(LiveMapCamera.shouldUpdateCamera(followPaused: false, reappliesOnFix: false,
                                                       vehicleOffCamera: false, forceHeadingReset: true),
                      "switching to North Up still forces a heading-0 reset")
    }

    func testPausedFollowCameraIsAFixedViewNotUserLocationFollow() {
        let frozen = LiveMapCamera.pausedFollowCamera(center: here, heading: 275, distance: 1_200)
        XCTAssertEqual(frozen, .course(center: here, heading: 275, distance: 1_200))
        if case .followUser = frozen {
            XCTFail("a paused pan must not leave MapKit in userLocation follow")
        }
        let bad = LiveMapCamera.pausedFollowCamera(center: here, heading: .nan, distance: 0)
        XCTAssertEqual(bad, .course(center: here, heading: 0, distance: LiveMapCamera.distance(onFoot: false)))
    }

    func testProgrammaticWatchdogClearsStaleFlagsAfter1_5Seconds() {
        let t0 = Date(timeIntervalSince1970: 5_000)
        XCTAssertFalse(LiveMapCamera.programmaticWriteExpired(writtenAt: nil, now: t0))
        XCTAssertFalse(LiveMapCamera.programmaticWriteExpired(writtenAt: t0, now: t0.addingTimeInterval(1.49)))
        XCTAssertTrue(LiveMapCamera.programmaticWriteExpired(writtenAt: t0, now: t0.addingTimeInterval(1.5)))
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogAction(writtenAt: t0, pendingNorthUpFollow: false,
                                                                now: t0.addingTimeInterval(1.0)), .none)
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogAction(writtenAt: t0, pendingNorthUpFollow: false,
                                                                now: t0.addingTimeInterval(1.5)),
                       .clear(applyPendingNorthUpFollow: false))
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogAction(writtenAt: t0, pendingNorthUpFollow: true,
                                                                now: t0.addingTimeInterval(2)),
                       .clear(applyPendingNorthUpFollow: true))
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogSeconds, 1.5, accuracy: 0.001)
    }

    func testWatchdogDeadlineUsesTheLastProgrammaticEvent() {
        XCTAssertTrue(LiveMapCamera.shouldBumpProgrammaticWatchdog(programmatic: true))
        XCTAssertFalse(LiveMapCamera.shouldBumpProgrammaticWatchdog(programmatic: false))
        let write = Date(timeIntervalSince1970: 9_000)
        let lastFrame = write.addingTimeInterval(2.0)
        // 1.5 s after the original write, but only 0.5 s after the last animation frame: still running.
        XCTAssertFalse(LiveMapCamera.programmaticWriteExpired(writtenAt: lastFrame,
                                                              now: write.addingTimeInterval(2.5)))
        XCTAssertEqual(LiveMapCamera.programmaticWatchdogAction(writtenAt: lastFrame, pendingNorthUpFollow: false,
                                                                now: write.addingTimeInterval(2.5)), .none)
        XCTAssertTrue(LiveMapCamera.programmaticWriteExpired(writtenAt: lastFrame,
                                                             now: lastFrame.addingTimeInterval(1.5)))
    }

    // MARK: Watchdog state machine (store run 6b1079c2: the view must never poll or self-retrigger)

    /// Runs the view's sleep loop against a fake clock and returns how many checks it made.
    private func checksUntilIdle(_ dog: inout ProgrammaticCameraWatchdog, start: Date,
                                 framesAt frameOffsets: [TimeInterval] = []) -> Int {
        var now = start
        var checks = 0
        var frames = frameOffsets.sorted()
        while let delay = dog.nextCheckDelay(now: now) {
            now = now.addingTimeInterval(delay)
            while let f = frames.first, start.addingTimeInterval(f) <= now {
                dog.noteFrame(at: start.addingTimeInterval(f))
                frames.removeFirst()
            }
            checks += 1
            if dog.isExpired(now: now) { dog.clear() }
            if checks > 100 { return checks }
        }
        return checks
    }

    func testWatchdogIsIdleUntilAWriteAndIgnoresStrayFrames() {
        var dog = ProgrammaticCameraWatchdog()
        let t0 = Date(timeIntervalSince1970: 20_000)
        XCTAssertFalse(dog.isActive)
        XCTAssertNil(dog.nextCheckDelay(now: t0))
        dog.noteFrame(at: t0)
        XCTAssertFalse(dog.isActive, "a frame with no write must not open a window")
        XCTAssertNil(dog.nextCheckDelay(now: t0.addingTimeInterval(1)))
        XCTAssertEqual(dog.action(pendingNorthUpFollow: true, now: t0), .none)
    }

    func testWatchdogWithNoNewCallbackChecksOnceAndStops() {
        var dog = ProgrammaticCameraWatchdog()
        let t0 = Date(timeIntervalSince1970: 21_000)
        dog.noteWrite(at: t0)
        XCTAssertEqual(dog.nextCheckDelay(now: t0)!, 1.5, accuracy: 0.001)
        XCTAssertEqual(checksUntilIdle(&dog, start: t0), 1, "one sleep, one check, then nothing is scheduled")
        XCTAssertFalse(dog.isActive)
        XCTAssertNil(dog.nextCheckDelay(now: t0.addingTimeInterval(60)))
    }

    func testWatchdogFramesExtendTheDeadlineButOnlyUpToTheHardLimit() {
        var dog = ProgrammaticCameraWatchdog()
        let t0 = Date(timeIntervalSince1970: 22_000)
        dog.noteWrite(at: t0)
        // A 2 s animation reporting every 0.5 s is not cleared at 1.5 s, and ends at the hard limit.
        for i in 1...4 { dog.noteFrame(at: t0.addingTimeInterval(Double(i) * 0.5)) }
        XCTAssertFalse(dog.isExpired(now: t0.addingTimeInterval(2.9)))
        XCTAssertTrue(dog.isExpired(now: t0.addingTimeInterval(3.0)))
        // Endless follow jitter (a frame every 0.1 s for a minute) still expires at the hard limit.
        var jitter = ProgrammaticCameraWatchdog()
        jitter.noteWrite(at: t0)
        let frames = stride(from: 0.1, through: 60.0, by: 0.1).map { $0 }
        let checks = checksUntilIdle(&jitter, start: t0, framesAt: frames)
        XCTAssertFalse(jitter.isActive)
        XCTAssertLessThanOrEqual(checks, 6, "bounded by the hard limit, not by the frame stream (\(checks))")
        XCTAssertEqual(ProgrammaticCameraWatchdog.hardLimitSeconds, 3, accuracy: 0.001)
    }

    func testWatchdogNeverSchedulesAZeroDelaySpin() {
        var dog = ProgrammaticCameraWatchdog()
        let t0 = Date(timeIntervalSince1970: 23_000)
        dog.noteWrite(at: t0)
        // Long past the deadline and still active (the check has not run yet): a minimum sleep, not 0.
        let late = dog.nextCheckDelay(now: t0.addingTimeInterval(30))!
        XCTAssertGreaterThanOrEqual(late, ProgrammaticCameraWatchdog.minimumSleepSeconds)
        XCTAssertEqual(dog.action(pendingNorthUpFollow: true, now: t0.addingTimeInterval(30)),
                       .clear(applyPendingNorthUpFollow: true))
    }

    func testWatchdogClearAndEndStopTheTimer() {
        var dog = ProgrammaticCameraWatchdog()
        let t0 = Date(timeIntervalSince1970: 24_000)
        dog.noteWrite(at: t0)
        dog.clear()
        XCTAssertNil(dog.nextCheckDelay(now: t0))
        XCTAssertFalse(dog.isExpired(now: t0.addingTimeInterval(100)))
        // A new write after a clear opens a fresh window.
        dog.noteWrite(at: t0.addingTimeInterval(50))
        XCTAssertFalse(dog.isExpired(now: t0.addingTimeInterval(51)))
        XCTAssertTrue(dog.isExpired(now: t0.addingTimeInterval(51.5)))
    }

    // MARK: Ended camera changes (MapKit's own follow vs the user)

    func testMapKitsOwnFollowNeverPausesEvenFarFromTheLastFix() {
        // MapKit's dot lags and is smoothed; the app's last fix may be a 100 m one. Its follow moves end a camera
        // change too, and used to pause follow by themselves.
        let far = here.offset(east: 300, north: 0)
        XCTAssertEqual(LiveMapCamera.outcomeOfEndedChange(positionedByUser: false, cameraCenter: far, vehicle: here),
                       .ignore)
    }

    func testAUserPanFarFromTheCarPausesFollow() {
        let far = here.offset(east: LiveMapCamera.followPauseMeters + 50, north: 0)
        XCTAssertEqual(LiveMapCamera.outcomeOfEndedChange(positionedByUser: true, cameraCenter: far, vehicle: here),
                       .pauseFollow)
    }

    func testAZoomOrSmallNudgeResumesFollow() {
        // A pinch zoom (center on the car) or a small pan makes MapKit stop following; follow must come back
        // instead of leaving a still map while the button says the map is following.
        XCTAssertEqual(LiveMapCamera.outcomeOfEndedChange(positionedByUser: true, cameraCenter: here, vehicle: here),
                       .resumeFollow)
        XCTAssertEqual(LiveMapCamera.outcomeOfEndedChange(positionedByUser: true,
                                                          cameraCenter: here.offset(east: 40, north: 0),
                                                          vehicle: here),
                       .resumeFollow)
        XCTAssertEqual(LiveMapCamera.outcomeOfEndedChange(positionedByUser: true, cameraCenter: here, vehicle: nil),
                       .resumeFollow, "no fix yet: keep following rather than freeze")
    }
}

/// Dec 14 2026: Follow glides toward where the car will be at the next fix, over the time between fixes.
final class FollowGlideTests: XCTestCase {
    private let here = GeoPoint(latitude: 41.0, longitude: -81.7)

    func testGlideMatchesTheTimeBetweenFixes() {
        XCTAssertEqual(LiveMapCamera.glideSeconds(sincePreviousFix: nil), 1.0, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.glideSeconds(sincePreviousFix: 1.2), 1.2, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.glideSeconds(sincePreviousFix: 0.1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.glideSeconds(sincePreviousFix: 9), 1.5, accuracy: 1e-9)
    }

    func testLeadMovesAheadAlongTheHeading() {
        let led = LiveMapCamera.leadCenter(here, heading: 90, speed: 20, seconds: 1)
        let en = here.eastNorth(to: led)
        XCTAssertEqual(en.east, 20, accuracy: 0.5)
        XCTAssertEqual(en.north, 0, accuracy: 0.5)
    }

    func testNoLeadWhenSlowOrUnknown() {
        XCTAssertEqual(LiveMapCamera.leadCenter(here, heading: 90, speed: 1, seconds: 1), here)
        XCTAssertEqual(LiveMapCamera.leadCenter(here, heading: 90, speed: nil, seconds: 1), here)
        XCTAssertEqual(LiveMapCamera.leadCenter(here, heading: 90, speed: -1, seconds: 1), here)
    }

    func testGlideRunsPastTheNextFix() {
        let d = LiveMapCamera.glideDuration(glideSeconds: 1, turnDegrees: 10)
        XCTAssertGreaterThan(d, 1, "the next fix arrives while the map is still moving")
        XCTAssertEqual(d, LiveMapCamera.glideOverlap, accuracy: 1e-9)
    }

    func testABigCatchUpGlidesLongerButNotForever() {
        let d = LiveMapCamera.glideDuration(glideSeconds: 1, turnDegrees: -150)
        XCTAssertEqual(d, 150 / LiveMapCamera.maxCameraTurnDegreesPerSecond, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.glideDuration(glideSeconds: 1.5, turnDegrees: 400),
                       LiveMapCamera.maxGlideSeconds, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.glideDuration(glideSeconds: .nan, turnDegrees: .nan),
                       LiveMapCamera.glideOverlap, accuracy: 1e-9)
    }

    func testTurnDegreesTakesTheShortWayRound() {
        XCTAssertEqual(LiveMapCamera.turnDegrees(from: 350, to: 20) ?? .nan, 30, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.turnDegrees(from: 20, to: 350) ?? .nan, -30, accuracy: 1e-9)
        XCTAssertNil(LiveMapCamera.turnDegrees(from: nil, to: 20))
    }

    func testTurnRateIsClampedToABelievableTurn() {
        XCTAssertEqual(LiveMapCamera.turnRate(previousHeading: 0, newHeading: 30, seconds: 1), 30, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.turnRate(previousHeading: 0, newHeading: 90, seconds: 1),
                       LiveMapCamera.maxLeadTurnDegreesPerSecond, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.turnRate(previousHeading: nil, newHeading: 90, seconds: 1), 0)
        XCTAssertEqual(LiveMapCamera.turnRate(previousHeading: 0, newHeading: 90, seconds: 0), 0)
    }

    func testLeadBendsRoundTheCorner() {
        // Heading east and turning right (clockwise) at 30 degrees a second: the lead aims 15 degrees right of
        // east (south of east), not straight off the outside of the bend.
        let straight = LiveMapCamera.leadCenter(here, heading: 90, speed: 10, seconds: 1)
        let bent = LiveMapCamera.leadCenter(here, heading: 90, speed: 10, seconds: 1, turnRate: 30)
        XCTAssertEqual(here.eastNorth(to: straight).north, 0, accuracy: 0.2)
        XCTAssertLessThan(here.eastNorth(to: bent).north, -2)
        XCTAssertEqual(here.distance(to: bent), 10, accuracy: 0.5)
    }

    func testLeadIsCappedAtTheMaxSpeed() {
        let led = LiveMapCamera.leadCenter(here, heading: 0, speed: 200, seconds: 1)
        XCTAssertEqual(here.distance(to: led), LiveMapCamera.maxLeadSpeed, accuracy: 1)
    }
}

/// Dec 16 2026 drive: Follow still stepped once a second. The camera now moves every frame along `FollowMotion`.
final class FollowMotionTests: XCTestCase {
    private let here = GeoPoint(latitude: 41.0, longitude: -81.7)
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private typealias Motion = LiveMapCamera.FollowMotion

    func testFirstFixStartsOnTheCarAndMovesWithIt() {
        let m = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 20, heading: 90, now: t0)
        XCTAssertEqual(m.center(at: t0).distance(to: here), 0, accuracy: 0.5)
        let half = here.eastNorth(to: m.center(at: t0.addingTimeInterval(0.5)))
        XCTAssertEqual(half.east, 10, accuracy: 0.5, "moves between fixes, not once a second")
        XCTAssertEqual(half.north, 0, accuracy: 0.5)
    }

    func testFramesBetweenFixesMoveInSmallEvenSteps() {
        let m = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 25, heading: 0, now: t0)
        var previous = m.center(at: t0)
        for i in 1...30 {
            let p = m.center(at: t0.addingTimeInterval(Double(i) * LiveMapCamera.followFrameSeconds))
            XCTAssertEqual(previous.distance(to: p), 25 * LiveMapCamera.followFrameSeconds, accuracy: 0.05)
            previous = p
        }
    }

    func testNextFixStartsWhereTheCameraIsSoNothingJumps() {
        let first = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 20, heading: 90, now: t0)
        let t1 = t0.addingTimeInterval(1)
        let shown = first.center(at: t1)
        // The real car is 5 m further than predicted.
        let fix = here.offset(east: 25, north: 0)
        let second = Motion.next(previous: first, fix: fix, fixAge: 0, speed: 20, heading: 90, now: t1)
        XCTAssertEqual(second.center(at: t1).distance(to: shown), 0, accuracy: 0.01, "no jump at the fix")
        // After the catch-up it is where the car is.
        let caughtUp = second.center(at: t1.addingTimeInterval(Motion.defaultCatchUpSeconds))
        XCTAssertEqual(caughtUp.distance(to: fix.offset(east: 20, north: 0)), 0, accuracy: 0.5)
    }

    func testStopsAfterTheLastFixIsTooOld() {
        let m = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 20, heading: 90, now: t0)
        let atLimit = m.center(at: t0.addingTimeInterval(Motion.maxExtrapolationSeconds))
        let later = m.center(at: t0.addingTimeInterval(30))
        XCTAssertEqual(atLimit.distance(to: later), 0, accuracy: 0.01)
    }

    func testStoppedCarHoldsStill() {
        let m = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 0.5, heading: 90, now: t0)
        XCTAssertEqual(m.center(at: t0.addingTimeInterval(1)).distance(to: here), 0, accuracy: 0.01)
    }

    func testFarGapJumpsInsteadOfGliding() {
        let first = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 20, heading: 90, now: t0)
        let far = here.offset(east: 2_000, north: 0)
        let t1 = t0.addingTimeInterval(1)
        let second = Motion.next(previous: first, fix: far, fixAge: 0, speed: 20, heading: 90, now: t1)
        XCTAssertEqual(second.center(at: t1).distance(to: far), 0, accuracy: 0.5)
    }

    func testHeadingTurnsTheShortWaySmoothly() {
        let first = Motion.next(previous: nil, fix: here, fixAge: 0, speed: 20, heading: 350, now: t0)
        let t1 = t0.addingTimeInterval(1)
        let second = Motion.next(previous: first, fix: here, fixAge: 0, speed: 20, heading: 10, now: t1)
        XCTAssertEqual(second.heading(at: t1), 350, accuracy: 0.01, "no jump at the fix")
        XCTAssertEqual(second.heading(at: t1.addingTimeInterval(0.5)), 0, accuracy: 0.5, "through north, not round")
        XCTAssertEqual(second.heading(at: t1.addingTimeInterval(2)), 10, accuracy: 0.01)
    }

    func testFrameLooksLikeUserOnlyForARealPanOrPinch() {
        XCTAssertFalse(LiveMapCamera.followFrameLooksLikeUser(written: here, writtenDistance: 1_500,
                                                               seen: here.offset(east: 2, north: 0), seenDistance: 1_500))
        XCTAssertTrue(LiveMapCamera.followFrameLooksLikeUser(written: here, writtenDistance: 1_500,
                                                              seen: here.offset(east: 80, north: 0), seenDistance: 1_500))
        XCTAssertTrue(LiveMapCamera.followFrameLooksLikeUser(written: here, writtenDistance: 1_500,
                                                              seen: here, seenDistance: 900))
        XCTAssertFalse(LiveMapCamera.followFrameLooksLikeUser(written: nil, writtenDistance: nil,
                                                               seen: here, seenDistance: 900))
    }

    func testNormalizedHeading() {
        XCTAssertEqual(LiveMapCamera.normalizedHeading(-10), 350, accuracy: 1e-9)
        XCTAssertEqual(LiveMapCamera.normalizedHeading(370), 10, accuracy: 1e-9)
    }
}
