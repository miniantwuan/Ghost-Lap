import XCTest

/// 6.9-inch App Store stills for the ios-appstore-screenshots workflow. Separate from the 6.1-inch
/// visual gate (`GhostLaneScreenshotTests`), which is skipped here and skips this class.
///
/// Each test launches with `-uitest-demo`, `-uitest-appstore-hide-ads`, and one DEBUG-only scene
/// argument. Live sessions are pre-seeded to mid-run (no real wait). Demo routes use fictional
/// names on a public Utah interstate / park visitor-center loop, with no house addresses.
final class GhostLaneAppStoreScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(ProcessInfo.processInfo.environment["APPSTORE_SCREENSHOTS"] != "1",
                      "App Store stills run only in the ios-appstore-screenshots workflow")
    }

    /// Live drive on Shore Road, mid-run, ahead of the seeded ghost (green "ahead of ghost").
    func testAppStore01DriveGhost() throws {
        let app = launch(["-uitest-appstore-drive-ghost"])
        tapTab(app, "tab.drive", title: "Drive")
        let stop = element(app, "driveStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 20), "the live drive shows Stop")
        XCTAssertTrue(waitForText(app, "ahead of ghost", timeout: 10),
                      "the scripted mid-run gap should read ahead of ghost (green)")
        // HUD is already green; give Apple Maps a moment to draw I-70 under the trace.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        snap("01-drive-ghost")
    }

    /// Live Track session on Cedar Circuit, mid lap 4, with LAST / BEST / LAPS filled and a green gap.
    func testAppStore02TrackLive() throws {
        let app = launch(["-uitest-appstore-track"])
        tapTab(app, "tab.drive", title: "Track")
        XCTAssertTrue(app.staticTexts["Cedar Circuit"].waitForExistence(timeout: 20),
                      "the track live screen shows the fictional circuit name")
        XCTAssertTrue(waitForText(app, "LAP 4", timeout: 10), "the still is mid-way through lap 4")
        XCTAssertTrue(waitForText(app, "vs best lap, same distance into the lap", timeout: 10),
                      "the gap to the seeded best lap should be visible")
        snap("02-track-live")
    }

    /// Live Walk/Run lap on Willow Path, mid lap 3, LAST and BEST filled, no End flag.
    func testAppStore03WalkLap() throws {
        let app = launch(["-uitest-appstore-walk-lap"])
        tapTab(app, "tab.drive", title: "Walk/Run")
        let stop = element(app, "driveStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 20), "the live walk shows Stop")
        XCTAssertTrue(waitForText(app, "This lap", timeout: 10),
                      "the Walk/Run lap HUD should show this lap's time")
        XCTAssertTrue(waitForText(app, "3:00.0", timeout: 5),
                      "BEST / LAST times must be fully visible, not truncated")
        XCTAssertTrue(waitForText(app, "/mi", timeout: 5),
                      "the pace under each lap time must be fully visible")
        XCTAssertFalse(app.staticTexts["End"].exists, "a live session must not show an End flag")
        snap("03-walk-lap")
    }

    func testAppStore04Plan() throws {
        let app = launch(["-uitest-appstore-plan"])
        tapTab(app, "tab.plan", title: "Plan")
        XCTAssertTrue(app.navigationBars["Plan"].firstMatch.waitForExistence(timeout: 10), "Plan is on screen")
        snap("04-plan")
    }

    func testAppStore05Summary() throws {
        let app = launch(["-uitest-appstore-summary"])
        tapTab(app, "tab.history", title: "History")
        let row = element(app, "historyDriveRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a seeded session is in History")
        row.tap()
        XCTAssertTrue(waitForText(app, "Shore Road", timeout: 10)
                        || element(app, "driveDetailSegments").waitForExistence(timeout: 10),
                      "the session summary opened")
        // Summary is already on screen; give Apple Maps a moment to draw I-70 under the path.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        snap("05-summary")
    }

    func testAppStore06Markers() throws {
        let app = launch(["-uitest-appstore-markers"])
        tapTab(app, "tab.markers", title: "Markers")
        XCTAssertTrue(app.navigationBars["Markers"].firstMatch.waitForExistence(timeout: 10),
                      "Markers is on screen")
        XCTAssertTrue(waitForText(app, "of the last", timeout: 10),
                      "a seeded weekday pattern should be visible")
        XCTAssertTrue(waitForText(app, "Recent Markers", timeout: 5),
                      "the Recent Markers header should sit above the tab bar at rest")
        XCTAssertTrue(waitForFullyVisibleChip(app, "Construction", timeout: 5),
                      "the Construction filter chip must be fully visible at rest")
        snap("06-markers")
    }

    func testAppStore07History() throws {
        let app = launch(["-uitest-appstore-history"])
        tapTab(app, "tab.history", title: "History")
        XCTAssertTrue(element(app, "historyDriveRow").waitForExistence(timeout: 10),
                      "demo sessions are listed")
        snap("07-history")
    }

    // MARK: - Helpers (kept local so GhostLaneScreenshotTests is untouched)

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-demo", "-uitest-appstore-hide-ads"] + extra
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

    private func tapTab(_ app: XCUIApplication, _ id: String, title: String) {
        let tab = element(app, id)
        if tab.waitForExistence(timeout: 5) { tab.tap() }
        _ = app.navigationBars[title].firstMatch.waitForExistence(timeout: 5)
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

    /// Construction is a Button (accessibility label), not a StaticText. The previous
    /// check only queried static texts, so it failed while the chip was already fully
    /// on screen. Wait until the chip's frame is stable and fully inside the window
    /// so a mid-cut chip would still fail.
    private func waitForFullyVisibleChip(_ app: XCUIApplication, _ title: String,
                                         timeout: TimeInterval) -> Bool {
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var lastFrame = CGRect.null
        var stablePolls = 0
        while Date() < deadline {
            if chip.exists {
                let frame = chip.frame
                let window = app.windows.firstMatch.exists ? app.windows.firstMatch.frame : app.frame
                if isFullyInside(frame, of: window) {
                    if !lastFrame.isNull, abs(frame.minX - lastFrame.minX) < 0.5,
                       abs(frame.minY - lastFrame.minY) < 0.5,
                       abs(frame.width - lastFrame.width) < 0.5,
                       abs(frame.height - lastFrame.height) < 0.5 {
                        stablePolls += 1
                        if stablePolls >= 2 { return true }
                    } else {
                        stablePolls = 0
                        lastFrame = frame
                    }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let frame = chip.exists ? chip.frame : .null
        let window = app.windows.firstMatch.exists ? app.windows.firstMatch.frame : app.frame
        print("Construction chip frame \(frame) window \(window) exists=\(chip.exists)")
        return chip.exists && isFullyInside(frame, of: window)
    }

    private func isFullyInside(_ frame: CGRect, of window: CGRect) -> Bool {
        frame.width > 1
            && frame.height > 1
            && frame.minX >= window.minX - 0.5
            && frame.minY >= window.minY - 0.5
            && frame.maxX <= window.maxX + 0.5
            && frame.maxY <= window.maxY + 0.5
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
