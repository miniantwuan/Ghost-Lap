import XCTest

/// Accessibility identifiers, copied from GhostLane/Logic/AccessibilityID.swift (a UI-test bundle cannot import the
/// app module). ci/check-layout.py fails if the two lists drift apart.
enum UIID {
    static let tabBar = "tabBar"
    static let driveStopButton = "driveStopButton"
    static let dropMarkerButton = "dropMarkerButton"
    static let liveMap = "liveMap"
    static let mapOrientation = "mapOrientation"
    static let driveHUD = "driveHUD"
    static let modeHoldOverlay = "modeHoldOverlay"
    static let driveStartButton = "driveStartButton"
    static let historyDriveRow = "historyDriveRow"
    static let driveDetailSegments = "driveDetailSegments"
    static let adBanner = "adBanner"
    static let tabHistory = "tab.history"
    static let tabPlan = "tab.plan"
    static let tabDrive = "tab.drive"
    static let tabMarkers = "tab.markers"
    static let tabRoutes = "tab.routes"
    static let rootHistory = "root.history"
    static let rootPlan = "root.plan"
    static let rootDrive = "root.drive"
    static let rootMarkers = "root.markers"
    static let rootRoutes = "root.routes"
    static let settingsButton = "settingsButton"
    static let settingsScreen = "settingsScreen"
    static let settingsTutorialButton = "settingsTutorialButton"
    static let tutorial = "tutorial"
    static let tutorialSkip = "tutorialSkip"
    static let tutorialNext = "tutorialNext"
    static func tutorialCard(_ index: Int) -> String { "tutorialCard.\(index)" }
    static let tutorialCardCount = 4
}

/// Visual gate for the ios-ui-screenshots Codemagic workflow: launches the app on a 6.1" iPhone simulator with
/// seeded demo data (`-uitest-demo`, DEBUG builds only), saves a PNG of every main screen, and fails if Stop or
/// Drop a marker touch the tab bar, if the live map does not run behind them, if the pill's highlight does not follow
/// the selected tab, or if a real hold on the center tab does not show / switch the mode picker.
///
/// Every XCUI call runs on the main thread (XCUICoordinate.press(forDuration:) raises "Must be called on the main
/// thread" otherwise), and every test launches its own app, so one test can never affect another.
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
        XCTAssertFalse(element(app, UIID.tutorial).exists, "a demo launch marks the tutorial as seen")
        snap("01-drive-idle")
        snap("01b-drive-header")
    }

    /// Drop a marker and Stop are compact buttons side by side in the live map's bottom-right corner (marker left of
    /// Stop), at least 44 x 44, above the tab band, and clear of the Apple Maps Legal link at the bottom-left.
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
        snap("02b-drive-corner-buttons")
        assertClear(stop, of: bar, "Stop")
        assertClear(marker, of: bar, "Drop a marker")
        XCTAssertTrue(stop.isHittable && marker.isHittable, "Stop and Drop a marker are hittable")
        for (e, name) in [(stop, "Stop"), (marker, "Drop a marker")] {
            XCTAssertGreaterThanOrEqual(e.frame.width, 44, "\(name) \(e.frame) is at least 44 pt wide")
            XCTAssertGreaterThanOrEqual(e.frame.height, 44, "\(name) \(e.frame) is at least 44 pt tall")
        }
        XCTAssertLessThanOrEqual(marker.frame.maxX, stop.frame.minX + 0.5, "the marker sits left of Stop")
        XCTAssertFalse(marker.frame.intersects(stop.frame), "the marker and Stop do not overlap")
        XCTAssertEqual(marker.frame.midY, stop.frame.midY, accuracy: 2, "the marker and Stop sit side by side")
        // The live map is full bleed: it runs down behind the buttons to the top of the tab band (no dark strip),
        // and both buttons are in its bottom-right quadrant.
        let map = element(app, UIID.liveMap)
        XCTAssertTrue(map.waitForExistence(timeout: 5), "live map exists")
        XCTAssertGreaterThanOrEqual(map.frame.maxY, stop.frame.maxY, "map \(map.frame) runs behind Stop \(stop.frame)")
        XCTAssertGreaterThanOrEqual(map.frame.maxY, bar.frame.minY - 1, "map reaches the top of the tab band \(bar.frame)")
        XCTAssertLessThanOrEqual(map.frame.maxY, bar.frame.minY + 1, "map does not go behind the tab band")
        for (e, name) in [(stop, "Stop"), (marker, "Drop a marker")] {
            XCTAssertGreaterThan(e.frame.midX, map.frame.midX, "\(name) \(e.frame) is in the right half of \(map.frame)")
            XCTAssertGreaterThan(e.frame.midY, map.frame.midY, "\(name) \(e.frame) is in the bottom half of \(map.frame)")
            XCTAssertLessThanOrEqual(e.frame.maxX, map.frame.maxX + 0.5, "\(name) stays on the map")
        }
        checkLegal(app, marker: marker, stop: stop, bar: bar, name: "02")
        // The Settings gear is the same system toolbar item as on History: it sits in the inline bar ABOVE the map,
        // so it does not cover the logo or Legal at the bottom-left, and it does not touch the corner buttons.
        // On iOS 26 a toolbar item reports a 36 pt frame but gets the system's larger tap area.
        let gear = settingsGear(app, root: UIID.rootDrive)
        XCTAssertTrue(gear.exists, "the Drive tab has the Settings gear")
        XCTAssertLessThanOrEqual(gear.frame.maxY, map.frame.minY + 1,
                                 "the gear \(gear.frame) is above the map \(map.frame), not over it")
        XCTAssertFalse(gear.frame.intersects(stop.frame) || gear.frame.intersects(marker.frame),
                       "the gear does not touch Stop or Drop a marker")
        XCTAssertGreaterThanOrEqual(gear.frame.width, 36, "the gear is at least 36 pt wide")
        XCTAssertGreaterThanOrEqual(gear.frame.height, 36, "the gear is at least 36 pt tall")
        let hud = element(app, UIID.driveHUD)
        XCTAssertTrue(hud.waitForExistence(timeout: 5), "the live HUD is on screen")
        XCTAssertGreaterThanOrEqual(hud.frame.minY, gear.frame.maxY - 0.5,
                                    "the live HUD " + String(describing: hud.frame) + " sits below the gear " + String(describing: gear.frame))
        snap("02c-drive-gear")
        snap("02d-drive-live-header")
    }

    /// A plain tap on the center tab must NOT show the hold picker (only a real hold, 0.4 s, does).
    func test03aTapDoesNotShowThePicker() throws {
        let app = launch(["-uitest-hold-linger-ms", "\(lingerMs)"])
        let center = element(app, UIID.tabDrive)
        let overlay = element(app, UIID.modeHoldOverlay)
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        XCTAssertFalse(overlay.exists, "picker does not exist before any hold")
        center.tap()
        XCTAssertFalse(overlay.waitForExistence(timeout: 2), "a plain tap does not show the picker (not even lingering)")
    }

    /// A REAL hold on the center tab (press-and-hold on the main thread) shows the picker; it lingers `lingerMs` after
    /// the release (DEBUG `-uitest-hold-linger-ms`, only ever started by a real hold) and then goes away.
    func test03bHoldShowsThePickerAndItGoesAway() throws {
        let app = launch(["-uitest-hold-linger-ms", "\(lingerMs)"])
        let center = element(app, UIID.tabDrive)
        let overlay = element(app, UIID.modeHoldOverlay)
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        XCTAssertFalse(overlay.exists, "picker does not exist before the hold")
        center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3), "picker shows after a real hold on the center tab")
        snap("03-mode-hold-overlay-live")
        let bar = element(app, UIID.tabBar)
        XCTAssertLessThanOrEqual(overlay.frame.maxY, bar.frame.minY + 0.5, "picker sits above the tab bar")
        XCTAssertEqual(center.label, "Drive", "releasing a hold in place does not change the mode")
        waitUntilGone(overlay, timeout: 15, "picker goes away after the linger", app: app)
    }

    /// Hold the center tab and slide onto the Walk chip: the mode becomes Walk (the center tab says "Walk"), then the
    /// same gesture onto the Drive chip brings it back.
    func test03cHoldAndSlideSwitchesTheMode() throws {
        let app = launch(["-uitest-hold-linger-ms", "\(lingerMs)"])
        let center = element(app, UIID.tabDrive)
        let overlay = element(app, UIID.modeHoldOverlay)
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        XCTAssertTrue(center.label.contains("Drive"), "starts in Drive (\(center.label))")
        // First hold only to learn where the picker's chips are (its frame, while it lingers).
        center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3), "picker shows after a hold")
        let frame = overlay.frame
        waitUntilGone(overlay, timeout: 15, "picker goes away after the linger", app: app)
        // The picker is `padding(6)` around three equal chips with 6 pt gaps: Drive, Walk/Run, Track.
        let chipWidth = (frame.width - 12 - 12) / 3
        func chipCenter(_ index: Int) -> CGVector {
            CGVector(dx: frame.minX + 6 + CGFloat(index) * (chipWidth + 6) + chipWidth / 2, dy: frame.midY)
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)

        center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: origin.withOffset(chipCenter(1)))
        let walked = waitForLabel(center, contains: "Walk")
        let afterWalk = attachDebugState(app, "03c-after-slide-to-walk")
        XCTAssertTrue(walked, "holding and sliding onto Walk/Run switches the mode (center tab label \(center.label); \(afterWalk))")
        snap("03-mode-switched-to-walk")
        waitUntilGone(overlay, timeout: 15, "picker goes away after the switch", app: app)

        center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: origin.withOffset(chipCenter(0)))
        let droveBack = waitForLabel(center, contains: "Drive")
        let afterDrive = attachDebugState(app, "03c-after-slide-to-drive")
        XCTAssertTrue(droveBack, "holding and sliding onto Drive switches back (center tab label \(center.label); \(afterDrive))")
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
        let root = tabRoot(app, UIID.rootHistory)
        let row = scrollUntilHistoryRowExists(app, root: root)
        XCTAssertTrue(row.waitForExistence(timeout: 2), "demo drives listed")
        snap("05-history")
        scrollUntilHittable(app, row, avoiding: element(app, UIID.tabBar))
        XCTAssertTrue(row.isHittable, "a drive row can be reached above the tab bar")
    }

    func test06DriveDetailScrolledToSegments() throws {
        let app = launch()
        showTab(app, UIID.tabHistory, title: "History")
        let root = tabRoot(app, UIID.rootHistory)
        let row = scrollUntilHistoryRowExists(app, root: root)
        XCTAssertTrue(row.waitForExistence(timeout: 2), "demo drives listed")
        scrollUntilHittable(app, row, avoiding: element(app, UIID.tabBar))
        XCTAssertTrue(row.isHittable, "a drive row can be tapped")
        row.tap()
        let segments = inRoot(root, UIID.driveDetailSegments, of: app)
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

    /// History scrolled to the very end: the last drive row is fully above the tab bar (Anthony saw it under the bar).
    /// Queries are scoped to `root.history` and to frames on the screen: inactive roots stay in the tree, offset
    /// 10,000 pt, and `app.collectionViews.firstMatch` once swiped one of those (visible frame empty).
    func test10HistoryScrolledToTheEnd() throws {
        let app = launch()
        showTab(app, UIID.tabHistory, title: "History")
        let bar = element(app, UIID.tabBar)
        let root = tabRoot(app, UIID.rootHistory)
        let row = scrollUntilHistoryRowExists(app, root: root)
        XCTAssertTrue(row.waitForExistence(timeout: 2), "demo drives listed")
        let screen = app.windows.firstMatch.frame
        let list = visibleScroll(in: root, screen: screen)
        for _ in 0..<6 {
            if list.exists { list.swipeUp(velocity: .fast) } else { root.swipeUp(velocity: .fast) }
        }
        sleep(1)  // let the scroll settle
        let rows = onScreen(in: root, identifier: UIID.historyDriveRow, screen: screen)
        XCTAssertFalse(rows.isEmpty, "drive rows are on screen at the end of History")
        snap("10-history-end")
        guard let last = rows.max(by: { $0.frame.maxY < $1.frame.maxY }) else { return }
        XCTAssertLessThanOrEqual(last.frame.maxY, bar.frame.minY + 0.5,
                                 "the last drive row \(last.frame) must end above the tab bar \(bar.frame)")
        XCTAssertTrue(last.isHittable, "the last drive row can be tapped")
        // Soft if no banner loaded (no-fill or the slot still at 0 pt). When one is on screen, the last row
        // must end above it — the banner is stacked in the tab, not drawn over the list.
        let banners = onScreen(in: root, identifier: UIID.adBanner, screen: screen)
            .filter { $0.frame.height >= 1 }
        if let banner = banners.max(by: { $0.frame.minY < $1.frame.minY }) {
            XCTAssertLessThanOrEqual(last.frame.maxY, banner.frame.minY + 0.5,
                                     "the last drive row \(last.frame) must end above the banner \(banner.frame)")
        } else {
            let note = XCTAttachment(string: "no on-screen adBanner in test10; last row \(last.frame), bar \(bar.frame)")
            note.name = "adBanner-test10"
            note.lifetime = .keepAlways
            add(note)
        }
    }

    /// The shipped bar (AppShellModel in the environment, stacked in a VStack) re-renders when the tab changes.
    func test11BarTracksSelectionA_ObservableModel() throws {
        let app = launch()
        tap(app, UIID.tabHistory)
        let history = element(app, UIID.tabHistory)
        let selected = waitSelected(history)
        sleep(1)
        let state = attachDebugState(app, "bar-tracks-history")
        snap("11-bar-tracks-history")
        XCTAssertTrue(state.contains("root.tab=history"), "RootView switched (\(state))")
        XCTAssertTrue(state.contains("bar.tab=history"), "the bar re-rendered with History (\(state))")
        XCTAssertTrue(selected, "tab.history has the selected trait (\(state))")
        XCTAssertFalse(element(app, UIID.tabDrive).isSelected, "tab.drive is not selected (\(state))")
    }

    /// Settings opens from the gear on Routes and holds the defaults, the tutorial replay, Remove Ads, Restore
    /// Purchases and the Privacy Policy.
    func test12Settings() throws {
        let app = launch()
        showTab(app, UIID.tabRoutes, title: "Routes")
        tap(app, UIID.settingsButton)
        let settings = element(app, UIID.settingsScreen)
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings opens from the gear")
        XCTAssertTrue(app.navigationBars["Settings"].firstMatch.waitForExistence(timeout: 5), "Settings title")
        sleep(1)
        snap("12-settings")
        for label in ["App mode", "Map orientation"] {
            XCTAssertTrue(app.staticTexts[label].firstMatch.exists || app.buttons[label].firstMatch.exists,
                          "Settings has \(label)")
        }
        XCTAssertTrue(element(app, UIID.settingsTutorialButton).exists, "Settings can replay the tutorial")
        // The store rows are at the end of the list.
        let restore = app.buttons["Restore Purchases"].firstMatch
        var tries = 0
        while !restore.isHittable && tries < 6 { app.swipeUp(); tries += 1 }
        snap("12-settings-store")
        XCTAssertTrue(restore.exists, "Restore Purchases moved into Settings")
        XCTAssertTrue(app.links["Privacy Policy"].firstMatch.exists || app.buttons["Privacy Policy"].firstMatch.exists,
                      "Privacy Policy moved into Settings")
    }

    /// The tutorial (forced with -uitest-show-tutorial): four cards, Next on each, Get started closes it.
    func test13TutorialCards() throws {
        let app = launch(["-uitest-show-tutorial"])
        let tutorial = element(app, UIID.tutorial)
        XCTAssertTrue(tutorial.waitForExistence(timeout: 10), "the tutorial shows when asked for")
        let next = element(app, UIID.tutorialNext)
        for index in 0..<UIID.tutorialCardCount {
            let card = element(app, UIID.tutorialCard(index))
            XCTAssertTrue(card.waitForExistence(timeout: 5), "tutorial card \(index + 1) shows")
            sleep(1)
            snap("13-tutorial-\(index + 1)")
            let screen = app.windows.firstMatch.frame
            XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(next.frame), "Next / Get started is on screen")
            next.tap()
        }
        waitUntilGone(tutorial, timeout: 5, "Get started closes the tutorial")
        XCTAssertTrue(element(app, UIID.tabBar).exists, "the app is behind it")
        assertDriveReachableAfterTutorial(app, after: "Get started")
    }

    /// Skip closes the tutorial from the first card; replay from Settings shows it again.
    func test14TutorialSkipAndReplay() throws {
        let app = launch(["-uitest-show-tutorial"])
        let tutorial = element(app, UIID.tutorial)
        XCTAssertTrue(tutorial.waitForExistence(timeout: 10))
        tap(app, UIID.tutorialSkip)
        waitUntilGone(tutorial, timeout: 5, "Skip closes the tutorial")
        assertDriveReachableAfterTutorial(app, after: "Skip")
        let gear = settingsGear(app, root: UIID.rootDrive)
        gear.tap()
        XCTAssertTrue(element(app, UIID.settingsScreen).waitForExistence(timeout: 10),
                      "the Settings gear opens Settings after Skip")
        tap(app, UIID.settingsTutorialButton)
        XCTAssertTrue(tutorial.waitForExistence(timeout: 10), "Settings replays the tutorial")
        snap("14-tutorial-replay")
        tap(app, UIID.tutorialSkip)
        waitUntilGone(tutorial, timeout: 5, "Skip closes the replayed tutorial")
        assertDriveReachableAfterTutorial(app, after: "replay Skip")
    }

    /// The Settings gear is on every tab root, in the same spot, and opens the same Settings sheet. Drive uses the
    /// same system toolbar as History, so the gear frame and title bar height match a toolbar tab within a few pt.
    func test15SettingsFromEveryTab() throws {
        let app = launch()
        var gears: [(String, CGRect)] = []
        var bars: [(String, CGRect)] = []
        let tabs: [(id: String, root: String, title: String)] = [
            (UIID.tabHistory, UIID.rootHistory, "History"),
            (UIID.tabPlan, UIID.rootPlan, "Plan"),
            (UIID.tabDrive, UIID.rootDrive, "Drive"),
            (UIID.tabMarkers, UIID.rootMarkers, "Markers"),
            (UIID.tabRoutes, UIID.rootRoutes, "Routes"),
        ]
        for tab in tabs {
            if tab.title == "Drive" {
                tap(app, tab.id)
                XCTAssertTrue(waitHittable(element(app, UIID.driveStartButton)), "Drive is the visible tab")
            } else {
                showTab(app, tab.id, title: tab.title)
            }
            let gear = settingsGear(app, root: tab.root)
            XCTAssertTrue(gear.waitForExistence(timeout: 10), "\(tab.title) has the Settings gear")
            XCTAssertTrue(gear.isHittable, "the \(tab.title) gear can be tapped")
            // On iOS 26 a system toolbar item reports a 36 pt frame but gets the system's larger
            // tap area, so it is a standard control (build 6b03515da07b611e753306b8 on 04d22a5:
            // History still measured 36 pt even with .fixedSize()). Drive now uses that same
            // toolbar item (no custom title-row chrome). Do not switch the toolbar gear to
            // .buttonStyle(.plain): that would drop the glass.
            let minSize: CGFloat = 36
            XCTAssertGreaterThanOrEqual(gear.frame.width, minSize,
                                        "\(tab.title) gear is at least \(minSize) pt wide")
            XCTAssertGreaterThanOrEqual(gear.frame.height, minSize,
                                        "\(tab.title) gear is at least \(minSize) pt tall")
            gears.append((tab.title, gear.frame))
            let nav = app.navigationBars[tab.title].firstMatch
            XCTAssertTrue(nav.waitForExistence(timeout: 5), "\(tab.title) has a navigation bar")
            bars.append((tab.title, nav.frame))
            gear.tap()
            XCTAssertTrue(element(app, UIID.settingsScreen).waitForExistence(timeout: 10),
                          "the gear on \(tab.title) opens Settings")
            XCTAssertTrue(app.navigationBars["Settings"].firstMatch.waitForExistence(timeout: 5), "Settings title")
            sleep(1)
            snap("15-settings-from-\(tab.title.lowercased())")
            app.buttons["Done"].firstMatch.tap()
            waitUntilGone(element(app, UIID.settingsScreen), timeout: 5, "Done closes Settings on \(tab.title)")
        }
        // Same spot on every tab (every gear is the same system toolbar item, centered in the inline bar).
        let first = gears[0]
        for (title, frame) in gears.dropFirst() {
            XCTAssertEqual(frame.midY, first.1.midY, accuracy: 12, "\(title) gear \(frame) vs \(first.0) gear \(first.1)")
            XCTAssertEqual(frame.midX, first.1.midX, accuracy: 12, "\(title) gear \(frame) vs \(first.0) gear \(first.1)")
        }
        let driveGear = gears.first { $0.0 == "Drive" }!.1
        let historyGear = gears.first { $0.0 == "History" }!.1
        XCTAssertEqual(driveGear.width, historyGear.width, accuracy: 4,
                       "Drive gear frame width matches History within a few pt")
        XCTAssertEqual(driveGear.height, historyGear.height, accuracy: 4,
                       "Drive gear frame height matches History within a few pt")
        let driveBar = bars.first { $0.0 == "Drive" }!.1
        let historyBar = bars.first { $0.0 == "History" }!.1
        XCTAssertEqual(driveBar.height, historyBar.height, accuracy: 4,
                       "Drive title bar height matches History within a few pt")
    }

    /// Speak lap times is OFF on a fresh install (a demo launch clears the key); the stored value of anyone who
    /// changed it is kept (logic tests).
    func test16SpeakLapTimesIsOffByDefault() throws {
        let app = launch()
        showTab(app, UIID.tabRoutes, title: "Routes")
        settingsGear(app, root: UIID.rootRoutes).tap()
        XCTAssertTrue(element(app, UIID.settingsScreen).waitForExistence(timeout: 10), "Settings opens")
        let toggle = app.switches["Speak each lap and the gap to best"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Settings has the Speak each lap switch")
        XCTAssertEqual(toggle.value as? String, "0", "Speak each lap is off by default (value \(String(describing: toggle.value)))")
        snap("16-speak-laps-off")
    }

    /// The live-map orientation button shows N / "North up" by default and flips to F / "Follow"
    /// immediately on tap, then back. Identifier and value stay in sync with AccessibilityID.
    func test17OrientationBadgeFlipsBetweenNorthUpAndFollow() throws {
        // The orientation button lives on the live map, which exists only during a session.
        // Start a Free drive the same way test02 does, then check the badge.
        let app = launch(["-uitest-free-drive"])
        tap(app, UIID.tabDrive)
        let stop = element(app, UIID.driveStopButton)
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "Stop shows during the free drive")
        let button = element(app, UIID.mapOrientation)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the orientation button is on Drive")
        XCTAssertTrue(waitHittable(button), "the orientation button is hittable")
        XCTAssertEqual(button.value as? String, "North up", "demo launch defaults to North Up")
        button.tap()
        XCTAssertEqual(button.value as? String, "Follow", "the badge flips to Follow on tap")
        button.tap()
        XCTAssertEqual(button.value as? String, "North up", "a second tap returns to North Up")
        snap("17-orientation-north-up")
    }

    // MARK: Helpers

    /// The Settings gear on an on-screen tab root (every root has one with the same identifier; parked roots are
    /// off screen and hidden from accessibility).
    private func settingsGear(_ app: XCUIApplication, root id: String) -> XCUIElement {
        let screen = app.windows.firstMatch.frame
        let root = element(app, id)
        let scoped = onScreen(in: root, identifier: UIID.settingsButton, screen: screen)
        if let gear = scoped.first { return gear }
        return app.buttons.matching(identifier: UIID.settingsButton).allElementsBoundByIndex
            .first(where: { $0.exists && screen.insetBy(dx: -1, dy: -1).intersects($0.frame) })
            ?? element(app, UIID.settingsButton)
    }

    /// The on-screen tab root (`root.history`, and so on). Inactive roots are parked 10,000 pt off screen.
    private func tabRoot(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let root = element(app, id)
        XCTAssertTrue(root.waitForExistence(timeout: 10), "\(id) exists")
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).intersects(root.frame) && root.frame.minX < 1_000,
                      "\(id) is the on-screen root (frame \(root.frame), screen \(screen))")
        return root
    }

    /// An identifier inside a tab root, preferring a descendant whose frame sits on the screen.
    private func inRoot(_ root: XCUIElement, _ id: String, of app: XCUIApplication) -> XCUIElement {
        let screen = app.windows.firstMatch.frame
        let on = onScreen(in: root, identifier: id, screen: screen)
        return on.first ?? root.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func onScreen(in root: XCUIElement, identifier: String, screen: CGRect) -> [XCUIElement] {
        root.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.width > 0 && $0.frame.height > 0
                && screen.insetBy(dx: -1, dy: -1).intersects($0.frame) }
    }

    /// The collection or scroll view of a tab root whose frame is on the screen (not a parked sibling).
    private func visibleScroll(in root: XCUIElement, screen: CGRect) -> XCUIElement {
        let candidates = root.collectionViews.allElementsBoundByIndex + root.scrollViews.allElementsBoundByIndex
        if let list = candidates.first(where: { $0.exists && $0.frame.width > 0
            && screen.insetBy(dx: -1, dy: -1).intersects($0.frame) }) {
            return list
        }
        return root
    }

    /// The Apple Maps Legal link (soft: MapKit does not always expose it; a missing link is reported, not failed).
    /// The map has no content margins, so Legal stays at its default bottom-left, and neither corner button may
    /// cover it.
    private func checkLegal(_ app: XCUIApplication, marker: XCUIElement, stop: XCUIElement, bar: XCUIElement,
                            name: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        // Scope to root.drive and keep only on-screen frames. `app.links["Legal"]` once matched a parked
        // tab's Legal at x=10,000 (test02 on 3d7b1a4).
        let drive = tabRoot(app, UIID.rootDrive)
        let screen = app.windows.firstMatch.frame
        _ = drive.links["Legal"].waitForExistence(timeout: 3)
        let legales = drive.links.matching(NSPredicate(format: "label == %@", "Legal")).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.width > 0 && $0.frame.height > 0
                && screen.insetBy(dx: -1, dy: -1).intersects($0.frame) && $0.frame.minX < 1_000 }
        let note: String
        if let legal = legales.first {
            note = "Legal \(legal.frame), marker \(marker.frame), Stop \(stop.frame), bar \(bar.frame)"
            XCTAssertFalse(legal.frame.intersects(stop.frame), "\(name): Stop covers Legal (\(note))",
                           file: file, line: line)
            XCTAssertFalse(legal.frame.intersects(marker.frame), "\(name): Drop a marker covers Legal (\(note))",
                           file: file, line: line)
            XCTAssertLessThanOrEqual(legal.frame.maxX, marker.frame.minX, "\(name): Legal is left of the buttons (\(note))",
                                     file: file, line: line)
            XCTAssertLessThanOrEqual(legal.frame.maxY, bar.frame.minY + 0.5, "\(name): Legal is above the band (\(note))",
                                     file: file, line: line)
        } else {
            note = "Legal link not exposed on the Drive root; check the \(name) screenshot by eye."
        }
        let attachment = XCTAttachment(string: note)
        attachment.name = "legal-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Reads the DEBUG probes (`debugState` from RootView, `debugBarState` from ModeTabBar: what each body last
    /// rendered, render counts, recent tab/mode changes) and attaches them, so a failing run shows the truth.
    @discardableResult
    private func attachDebugState(_ app: XCUIApplication, _ name: String) -> String {
        func read(_ id: String) -> String {
            let e = element(app, id)
            return e.waitForExistence(timeout: 2) ? e.label : "\(id) not found"
        }
        let text = "debugState: \(read("debugState"))\ndebugBarState: \(read("debugBarState"))"
        let attachment = XCTAttachment(string: text)
        attachment.name = "debug-state-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
        return text.replacingOccurrences(of: "\n", with: " | ")
    }

    /// How long the DEBUG picker lingers after a real hold, so the main-thread test can look at it.
    private let lingerMs = 5000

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
        // The pill's highlight follows the selection (52333be left it stuck on Drive over every other tab): the
        // selected button has the selected trait and Drive does not, and the pixels agree (accent-colored label).
        let selected = element(app, id)
        let drive = element(app, UIID.tabDrive)
        let isSelected = waitSelected(selected)
        let state = attachDebugState(app, "after-tapping-\(id)")
        XCTAssertTrue(isSelected, "\(id) is the selected tab button (\(state))")
        XCTAssertFalse(drive.isSelected, "tab.drive must not be selected while \(title) is (\(state))")
        sleep(1)  // let the highlight settle before the pixels are read
        let shot = XCUIScreen.main.screenshot()
        let windowWidth = app.windows.firstMatch.frame.width
        XCTAssertGreaterThan(accentPixels(in: selected.frame, of: shot, windowWidth: windowWidth), 25,
                             "the pill highlights \(title) (accent label in \(selected.frame))")
        XCTAssertLessThan(accentPixels(in: drive.frame, of: shot, windowWidth: windowWidth), 10,
                          "the pill must not still highlight Drive while \(title) is shown")
    }

    private func waitSelected(_ e: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: e)
        return XCTWaiter().wait(for: [selected], timeout: timeout) == .completed
    }

    private func waitForLabel(_ e: XCUIElement, contains text: String, timeout: TimeInterval = 10) -> Bool {
        let match = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: e)
        return XCTWaiter().wait(for: [match], timeout: timeout) == .completed
    }

    private func waitUntilGone(_ e: XCUIElement, timeout: TimeInterval, _ message: String, app: XCUIApplication? = nil,
                               file: StaticString = #filePath, line: UInt = #line) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: e)
        let result = XCTWaiter().wait(for: [gone], timeout: timeout)
        // On a timeout, record the bar's hold phase so a failing run shows why the element stayed.
        let state = (result != .completed && app != nil) ? " (\(attachDebugState(app!, "still-there")))" : ""
        XCTAssertEqual(result, .completed, message + state, file: file, line: line)
    }

    /// After Skip / Get started, the Drive screen under the cover must actually be reachable.
    /// Clearing `AccessibilityID.tutorial` alone would let `exists == false` pass while a stuck
    /// invisible cover still ate taps (8160389). Start drive and the Settings gear have to be
    /// hittable or this fails.
    private func assertDriveReachableAfterTutorial(_ app: XCUIApplication, after action: String) {
        XCTAssertTrue(waitHittable(element(app, UIID.driveStartButton)),
                      "Start drive is reachable after \(action)")
        let gear = settingsGear(app, root: UIID.rootDrive)
        XCTAssertTrue(waitHittable(gear), "the Settings gear is reachable after \(action)")
    }

    /// Counts pixels close to the app accent (about 125, 245, 224) inside `frame` (points) of a screenshot.
    private func accentPixels(in frame: CGRect, of shot: XCUIScreenshot, windowWidth: CGFloat) -> Int {
        guard let cg = shot.image.cgImage, windowWidth > 0 else { return 0 }
        let scale = CGFloat(cg.width) / windowWidth
        let rect = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale,
                          height: frame.height * scale).integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, let crop = cg.cropping(to: rect) else { return 0 }
        let w = crop.width, h = crop.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
            if (95...155).contains(r) && g >= 205 && b >= 185 && b <= 245 { count += 1 }
        }
        return count
    }

    private func waitHittable(_ e: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: e)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// Drags the lower part of the screen upward (above the tab band, and below the map on the drive detail, so the
    /// map does not take the drag) until `e` is hittable and clear of `bar`.
    /// Swipes the on-screen History list (scoped to `root.history`) until a drive row exists in the tree.
    /// After the banner took real height, a lazy List does not create off-screen rows, so a bare
    /// `waitForExistence` on `historyDriveRow` timed out in test05 / test10 (8c851ce).
    @discardableResult
    private func scrollUntilHistoryRowExists(_ app: XCUIApplication, root: XCUIElement, limit: Int = 8) -> XCUIElement {
        let screen = app.windows.firstMatch.frame
        var row = inRoot(root, UIID.historyDriveRow, of: app)
        if row.waitForExistence(timeout: 1) { return row }
        let list = visibleScroll(in: root, screen: screen)
        for _ in 0..<limit {
            if list.exists { list.swipeUp() } else { root.swipeUp() }
            row = inRoot(root, UIID.historyDriveRow, of: app)
            if row.waitForExistence(timeout: 1) { return row }
        }
        return row
    }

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
