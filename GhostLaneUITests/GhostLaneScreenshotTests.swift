import XCTest

/// Accessibility identifiers, copied from GhostLane/Logic/AccessibilityID.swift (a UI-test bundle cannot import the
/// app module). ci/check-layout.py fails if the two lists drift apart.
enum UIID {
    static let tabBar = "tabBar"
    static let driveStopButton = "driveStopButton"
    static let dropMarkerButton = "dropMarkerButton"
    static let modeHoldOverlay = "modeHoldOverlay"
    static let driveStartButton = "driveStartButton"
    static let historyDriveRow = "historyDriveRow"
    static let driveDetailSegments = "driveDetailSegments"
    static let tabHistory = "tab.history"
    static let tabPlan = "tab.plan"
    static let tabDrive = "tab.drive"
    static let tabMarkers = "tab.markers"
    static let tabRoutes = "tab.routes"
}

/// Visual gate for the ios-ui-screenshots Codemagic workflow: launches the app on a 6.1" iPhone simulator with
/// seeded demo data (`-uitest-demo`, DEBUG builds only), saves a PNG of every main screen, and fails if Stop or
/// Drop a marker touch the tab bar or if the center-tab hold picker does not show while held.
///
/// Screenshots are XCTAttachments (lifetime .keepAlways, inside the .xcresult) and are also written as PNGs to
/// $SCREENSHOT_DIR (xcodebuild passes TEST_RUNNER_SCREENSHOT_DIR through), falling back to the temp directory.
final class GhostLaneScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: Screens

    func test01DriveIdle() throws {
        let app = launch()
        tap(app, UIID.tabDrive)
        let start = element(app, UIID.driveStartButton)
        XCTAssertTrue(start.waitForExistence(timeout: 10), "idle Drive shows the Start button")
        XCTAssertTrue(waitHittable(start), "Start is on screen and tappable (the Drive tab is the visible one)")
        XCTAssertFalse(element(app, UIID.driveStopButton).exists, "no Stop while idle")
        XCTAssertFalse(element(app, UIID.dropMarkerButton).exists, "no marker button while idle")
        XCTAssertFalse(app.buttons["Allow location"].exists, "demo mode never shows the Allow location card")
        snap("01-drive-idle")
    }

    func test02FreeDriveMarkerAndStopClearTheTabBar() throws {
        let app = launch(["-uitest-free-drive"])
        tap(app, UIID.tabDrive)
        let stop = element(app, UIID.driveStopButton)
        let marker = element(app, UIID.dropMarkerButton)
        let bar = element(app, UIID.tabBar)
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "Stop shows during the free drive")
        XCTAssertTrue(marker.waitForExistence(timeout: 5), "Drop a marker shows during a free drive")
        sleep(2)  // a couple of scripted fixes, so the map and stats settle for the screenshot
        snap("02-drive-free-drive")
        assertClear(stop, of: bar, "Stop")
        assertClear(marker, of: bar, "Drop a marker")
        XCTAssertLessThanOrEqual(marker.frame.maxY, stop.frame.minY + 0.5, "marker sits above Stop, not on it")
        XCTAssertTrue(stop.isHittable, "Stop is hittable")
        XCTAssertTrue(marker.isHittable, "Drop a marker is hittable")
    }

    /// A real hold: the press runs on a background queue while the main thread checks the picker mid-gesture.
    func test03HoldShowsThePickerWhileHeldAndHidesItOnRelease() throws {
        let app = launch()
        let center = element(app, UIID.tabDrive)
        let overlay = element(app, UIID.modeHoldOverlay)
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        // The picker is not in the view tree at all until the hold fires.
        XCTAssertFalse(overlay.exists, "picker does not exist before the hold")
        let target = center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let released = expectation(description: "press released")
        DispatchQueue.global(qos: .userInitiated).async {
            target.press(forDuration: 4.0)
            released.fulfill()
        }
        XCTAssertTrue(overlay.waitForExistence(timeout: 3.5), "picker shows while the center tab is held")
        snap("03-mode-hold-overlay-live")
        let bar = element(app, UIID.tabBar)
        if bar.exists {
            XCTAssertLessThanOrEqual(overlay.frame.maxY, bar.frame.minY + 0.5, "picker sits above the tab bar")
        }
        wait(for: [released], timeout: 10)
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: overlay)
        wait(for: [gone], timeout: 5)
    }

    /// Still screenshot of the picker (`-uitest-show-mode-picker` keeps it up); the live test above asserts the hold.
    func test04ModePickerScreenshot() throws {
        let app = launch(["-uitest-show-mode-picker"])
        XCTAssertTrue(element(app, UIID.modeHoldOverlay).waitForExistence(timeout: 10))
        snap("04-mode-hold-overlay")
    }

    func test05History() throws {
        let app = launch()
        showTab(app, UIID.tabHistory, title: "History")
        let row = element(app, UIID.historyDriveRow)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "demo drives listed")
        snap("05-history")
        scrollUntilHittable(app, row, avoiding: element(app, UIID.tabBar))
        XCTAssertTrue(row.isHittable, "a drive row can be reached above the tab bar")
    }

    func test06DriveDetailScrolledToSegments() throws {
        let app = launch()
        showTab(app, UIID.tabHistory, title: "History")
        let row = element(app, UIID.historyDriveRow)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "demo drives listed")
        scrollUntilHittable(app, row, avoiding: element(app, UIID.tabBar))
        XCTAssertTrue(row.isHittable, "a drive row can be tapped")
        row.tap()
        let segments = element(app, UIID.driveDetailSegments)
        XCTAssertTrue(segments.waitForExistence(timeout: 10), "drive detail shows the Segments row")
        let bar = element(app, UIID.tabBar)
        scrollUntilHittable(app, segments, avoiding: bar)
        snap("06-drive-detail-segments")
        assertClear(segments, of: bar, "Segments row")
        XCTAssertTrue(segments.isHittable, "Segments row can be reached")
    }

    func test07Routes() throws {
        let app = launch()
        showTab(app, UIID.tabRoutes, title: "Routes")
        snap("07-routes")
    }

    func test08Plan() throws {
        let app = launch()
        showTab(app, UIID.tabPlan, title: "Plan")
        snap("08-plan")
    }

    func test09Markers() throws {
        let app = launch()
        showTab(app, UIID.tabMarkers, title: "Markers")
        snap("09-markers")
    }

    // MARK: Helpers

    @discardableResult
    private func launch(_ extra: [String] = []) -> XCUIApplication {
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
        XCTAssertTrue(element(app, UIID.tabBar).waitForExistence(timeout: 30), "tab bar appears")
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ app: XCUIApplication, _ id: String) {
        let e = element(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(id) exists")
        e.tap()
    }

    /// Taps a tab and checks that ITS screen is the one on top. Every tab root stays mounted, so "exists" alone proves
    /// nothing (7540dc0 left the Drive card drawn over every tab while the pill highlighted the right one). So:
    /// the tab's navigation bar must sit inside the screen (an inactive root is parked far off screen), and the Drive
    /// card's Start button must not be hittable (it was, through the other tabs, when Drive covered them).
    private func showTab(_ app: XCUIApplication, _ id: String, title: String) {
        tap(app, id)
        let nav = app.navigationBars[title].firstMatch
        XCTAssertTrue(nav.waitForExistence(timeout: 10), "\(title) navigation bar exists")
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(nav.frame.width > 100 && screen.insetBy(dx: -1, dy: -1).contains(nav.frame),
                      "\(title) screen is on screen (nav bar frame \(nav.frame), screen \(screen))")
        let driveStart = element(app, UIID.driveStartButton)
        XCTAssertFalse(driveStart.exists && driveStart.isHittable, "the Drive card must not cover \(title)")
    }

    private func waitHittable(_ e: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: e)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// Drags the lower part of the screen upward (above the tab band, and below the map on the drive detail, so the
    /// map does not take the drag) until `e` is hittable and clear of `bar`.
    private func scrollUntilHittable(_ app: XCUIApplication, _ e: XCUIElement, avoiding bar: XCUIElement? = nil) {
        var tries = 0
        while tries < 8 && (!e.isHittable || (bar.map { e.frame.intersects($0.frame) } ?? false)) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.80))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: to)
            tries += 1
        }
    }

    private func assertClear(_ e: XCUIElement, of bar: XCUIElement, _ name: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(bar.exists, "tab bar exists", file: file, line: line)
        XCTAssertFalse(e.frame.intersects(bar.frame),
                       "\(name) \(e.frame) must not intersect the tab bar \(bar.frame)", file: file, line: line)
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let env = ProcessInfo.processInfo.environment
        let dir = env["SCREENSHOT_DIR"] ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("GhostLaneScreenshots")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        try? shot.pngRepresentation.write(to: url)
    }
}
