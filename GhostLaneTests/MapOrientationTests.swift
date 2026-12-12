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
        XCTAssertEqual(MapOrientation.northUp.accessibilityLabel(followPaused: true), "Map orientation")
        XCTAssertEqual(MapOrientation.northUp.accessibilityValue, "North up")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityValue, "Follow")
        XCTAssertEqual(MapOrientation.northUp.modeName, "North up")
        XCTAssertEqual(MapOrientation.headingUp.modeName, "Follow")
        XCTAssertEqual(MapOrientation.northUp.accessibilityHint, "Switches to Follow, so the map turns with you")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityHint, "Switches to North up")
        for mode in MapOrientation.allCases {
            for paused in [false, true] {
                let spoken = [
                    mode.accessibilityLabel(followPaused: paused),
                    mode.accessibilityValue(followPaused: paused),
                    mode.accessibilityHint(followPaused: paused),
                    mode.modeName,
                ].joined(separator: " ")
                XCTAssertFalse(spoken.lowercased().contains("heading up"),
                               "VoiceOver and Settings must say Follow, not heading up: \(spoken)")
            }
        }
    }

    func testPausedValueAndLabelKeepTheCurrentMode() {
        XCTAssertEqual(MapOrientation.headingUp.accessibilityValue(followPaused: true), "Follow, paused")
        XCTAssertEqual(MapOrientation.northUp.accessibilityValue(followPaused: true), "North up, paused")
        XCTAssertEqual(MapOrientation.headingUp.accessibilityHint(followPaused: true), "Recenters the map on you")
        XCTAssertEqual(MapOrientation.northUp.accessibilityHint(followPaused: true), "Recenters the map on you")
        XCTAssertEqual(MapOrientation.followPausedAnnouncement, "Map stopped following you")
        // Paused cue: outline (not the filled Follow arrow) and the same N/F badge letter.
        XCTAssertEqual(MapOrientation.headingUp.systemImage(followPaused: false), "location.north.line.fill")
        XCTAssertEqual(MapOrientation.headingUp.systemImage(followPaused: true), "location.north.line")
        XCTAssertEqual(MapOrientation.northUp.systemImage(followPaused: true), "location.north")
        XCTAssertEqual(MapOrientation.northUp.systemImage(followPaused: false), "location.north")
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
        XCTAssertEqual(LiveMapCamera.choose(.northUp, headingAvailable: true, location: here, course: 275,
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
                       "north-up / compass follow is not rewritten on every fix")
        XCTAssertTrue(LiveMapCamera.shouldUpdateCamera(followPaused: false, reappliesOnFix: false,
                                                       vehicleOffCamera: false, forceHeadingReset: true),
                      "switching to North Up still forces a heading-0 reset")
    }

    func testFirstTapWhilePausedResumesTheCurrentMode() {
        let resumeFollow = MapOrientation.buttonAction(current: .headingUp, followPaused: true)
        XCTAssertEqual(resumeFollow, .resume(.headingUp))
        XCTAssertEqual(resumeFollow.orientation, .headingUp)
        XCTAssertFalse(resumeFollow.didToggle, "a pan must not flip Follow to North Up on the first tap")
        XCTAssertFalse(resumeFollow.resetHeadingToNorth)

        let resumeNorth = MapOrientation.buttonAction(current: .northUp, followPaused: true)
        XCTAssertEqual(resumeNorth, .resume(.northUp))
        XCTAssertFalse(resumeNorth.didToggle)
        XCTAssertTrue(resumeNorth.resetHeadingToNorth, "resuming North Up still locks heading at 0")

        let toggleToFollow = MapOrientation.buttonAction(current: .northUp, followPaused: false)
        XCTAssertEqual(toggleToFollow, .toggle(to: .headingUp))
        XCTAssertTrue(toggleToFollow.didToggle)
        XCTAssertFalse(toggleToFollow.resetHeadingToNorth)

        let toggleToNorth = MapOrientation.buttonAction(current: .headingUp, followPaused: false)
        XCTAssertEqual(toggleToNorth, .toggle(to: .northUp))
        XCTAssertTrue(toggleToNorth.didToggle)
        XCTAssertTrue(toggleToNorth.resetHeadingToNorth)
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
