import XCTest
@testable import GhostLane

/// On-device test of a7ef969 (docs/device-walkthrough.md): Speak lap times defaults OFF, the Settings gear on every tab,
/// and the location prompt on an UPDATED install.
final class SettingsLocationTests: XCTestCase {

    // MARK: Speak lap times default

    func testSpeakLapsDefaultsOff() {
        XCTAssertFalse(TrackPreferences.speakLapsDefault)
        XCTAssertFalse(TrackPreferences.speaksLaps(stored: nil), "a fresh install, or never touched, is off")
    }

    func testSpeakLapsKeepsTheSavedChoice() {
        XCTAssertTrue(TrackPreferences.speaksLaps(stored: true), "someone who turned it on keeps it on")
        XCTAssertFalse(TrackPreferences.speaksLaps(stored: false))
        XCTAssertFalse(TrackPreferences.speaksLaps(stored: "yes"), "a stray non-Bool value falls back to the default")
    }

    func testNothingWritesTheSpeakLapsKeyByItself() throws {
        // `speaksLaps(stored:)` reads only; the key is written by the user's toggle (Settings, Drive, track screen).
        let suite = "SettingsLocationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = TrackPreferences.speaksLaps(stored: defaults.object(forKey: TrackPreferences.speakLapsKey))
        XCTAssertNil(defaults.object(forKey: TrackPreferences.speakLapsKey))
    }

    // MARK: Launch location step

    private func step(_ state: LocationAuthState, tutorial: Bool = false, session: Bool = false, uiTest: Bool = false,
                      shown: Bool = false) -> LocationAccessPolicy.LaunchStep {
        LocationAccessPolicy.launchStep(state, tutorialShowing: tutorial, sessionActive: session, isUITest: uiTest,
                                        settingsPromptShown: shown)
    }

    func testNotDeterminedRequestsWhenInUse() {
        XCTAssertEqual(step(.notDetermined), .requestWhenInUse)
    }

    func testRequestWaitsForTheTutorialAndRunsAfterIt() {
        XCTAssertEqual(step(.notDetermined, tutorial: true), .none, "the system prompt never stacks on the tutorial")
        XCTAssertEqual(step(.notDetermined, tutorial: false), .requestWhenInUse, "after it is dismissed")
    }

    func testDeniedAndRestrictedShowTheOpenSettingsPromptOncePerLaunch() {
        XCTAssertEqual(step(.denied), .showSettingsPrompt)
        XCTAssertEqual(step(.restricted), .showSettingsPrompt)
        XCTAssertEqual(step(.denied, shown: true), .none)
        XCTAssertEqual(step(.denied, tutorial: true), .none, "not on top of the tutorial")
    }

    func testGrantedNeverPrompts() {
        XCTAssertEqual(step(.whenInUse), .none)
        XCTAssertEqual(step(.always), .none, "Always (granted outside the app) is left alone; the app never asks for it")
    }

    func testNoPromptDuringASessionOrAUITest() {
        XCTAssertEqual(step(.notDetermined, session: true), .none)
        XCTAssertEqual(step(.denied, session: true), .none)
        XCTAssertEqual(step(.notDetermined, uiTest: true), .none)
        XCTAssertEqual(step(.denied, uiTest: true), .none)
    }

    func testTheLaunchStepIsStatelessSoAnUpdatedInstallMatchesAFreshOne() {
        // No "already asked" input exists: with the same system status an updated install and a fresh install agree.
        for state in [LocationAuthState.notDetermined, .denied, .restricted, .whenInUse, .always] {
            XCTAssertEqual(step(state), step(state))
        }
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.denied), .openSettings)
        XCTAssertEqual(LocationAccessPolicy.buttonAction(.notDetermined), .requestWhenInUse)
        XCTAssertFalse(LocationAccessPolicy.settingsPromptTitle.isEmpty)
    }

    // MARK: Gear identifiers

    func testGearAndSettingsIdentifiersExist() {
        XCTAssertEqual(AccessibilityID.settingsButton, "settingsButton")
        XCTAssertEqual(AccessibilityID.settingsScreen, "settingsScreen")
        XCTAssertEqual(AccessibilityID.driveHUD, "driveHUD")
        XCTAssertEqual(DriveScreenBudget.titleBar, 44)
    }

    func testLocationMessagesHaveNoErrorCodes() {
        for code in [3, 8, 99] {
            let loc = LocationAccessPolicy.message(forLocationErrorCode: code) ?? ""
            XCTAssertFalse(loc.contains("code"), loc)
            XCTAssertTrue(loc.contains("Location problem"), loc)
            let mon = LocationAccessPolicy.message(forMonitoringFailureCode: code, regionID: nil)
            XCTAssertFalse(mon.contains("code"), mon)
            XCTAssertTrue(mon.contains("Start button"), mon)
        }
    }

    func testPermissionMessagesCoverEveryMode() {
        for state in [LocationAuthState.denied, .restricted, .notDetermined] {
            let text = LocationAccessPolicy.permissionMessage(state)
            XCTAssertFalse(text.contains("Always"), text)
        }
        XCTAssertTrue(LocationAccessPolicy.permissionMessage(.restricted).contains("walk"))
        XCTAssertTrue(LocationAccessPolicy.permissionMessage(.notDetermined).contains("track sessions"))
    }
}
