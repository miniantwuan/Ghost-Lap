import XCTest

/// 6.9-inch App Store stills for the ios-appstore-screenshots workflow. Separate from the 6.1-inch
/// visual gate (`GhostLaneScreenshotTests`), which is skipped here and skips this class.
///
/// Each test launches with `-uitest-demo` plus one DEBUG-only scene argument, waits until the
/// scripted live session shows a gap or a lap, and writes a named PNG to $SCREENSHOT_DIR.
/// Demo routes use fictional names and a basin with no house addresses.
final class GhostLaneAppStoreScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(ProcessInfo.processInfo.environment["APPSTORE_SCREENSHOTS"] != "1",
                      "App Store stills run only in the ios-appstore-screenshots workflow")
    }

    /// Live drive on Shore Road, ahead of the seeded ghost (green "ahead of ghost").
    func testAppStore01DriveGhost() throws {
        let app = launch(["-uitest-appstore-drive-ghost"])
        tapDriveTab(app)
        let stop = element(app, "driveStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 20), "the live drive shows Stop")
        XCTAssertTrue(waitForText(app, "ahead of ghost", timeout: 25),
                      "the scripted gap should read ahead of ghost (green)")
        snap("01-drive-ghost")
    }

    /// Live Track session on Cedar Circuit, with a gap to the seeded best lap.
    func testAppStore02TrackLive() throws {
        let app = launch(["-uitest-appstore-track"])
        tapDriveTab(app)
        XCTAssertTrue(app.staticTexts["Cedar Circuit"].waitForExistence(timeout: 20),
                      "the track live screen shows the fictional circuit name")
        XCTAssertTrue(waitForText(app, "vs best lap, same distance into the lap", timeout: 35),
                      "once lap 1 is rolling, the gap to the seeded best lap should be visible")
        snap("02-track-live")
    }

    /// Live Walk/Run lap session on Willow Path, with the lap HUD and a gap to best.
    func testAppStore03WalkLap() throws {
        let app = launch(["-uitest-appstore-walk-lap"])
        tapDriveTab(app)
        let stop = element(app, "driveStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 20), "the live walk shows Stop")
        // The lap HUD is up immediately; wait until lap 1 is running so the still shows a live lap time.
        // A gap to a prior best is not required: ModeFiltering.bestTrackLap only counts track-mode runs.
        XCTAssertTrue(waitForText(app, "This lap", timeout: 45),
                      "after the first line crossing, the Walk/Run lap HUD should show this lap's time")
        snap("03-walk-lap")
    }

    // MARK: - Helpers (kept local so GhostLaneScreenshotTests is untouched)

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-demo"] + extra
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Allow While Using App", "Allow Once", "Allow", "OK", "Don\u{2019}t Allow"] {
                let button = alert.buttons[title]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
        XCTAssertTrue(element(app, "tabBar").waitForExistence(timeout: 30), "tab bar appears")
        return app
    }

    private func tapDriveTab(_ app: XCUIApplication) {
        let tab = element(app, "tab.drive")
        if tab.waitForExistence(timeout: 5) { tab.tap() }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitForText(_ app: XCUIApplication, _ text: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.staticTexts[text].exists { return true }
            if app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch.exists {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        return app.staticTexts[text].exists
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let env = ProcessInfo.processInfo.environment
        let dir = env["SCREENSHOT_DIR"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("GhostLaneAppStoreScreenshots")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        try? shot.pngRepresentation.write(to: url)
    }
}
