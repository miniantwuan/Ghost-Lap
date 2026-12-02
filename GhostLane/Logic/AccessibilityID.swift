import Foundation

/// Accessibility identifiers the UI tests (GhostLaneUITests) and the screenshot workflow find views by.
/// GhostLaneUITests keeps its own copy of these strings (a UI-test bundle cannot import the app module);
/// `ci/check-layout.py` fails if the two lists drift apart or a view stops setting one.
enum AccessibilityID {
    /// The floating tab pill (its frame is the tab bar the Stop / marker frames must not touch).
    static let tabBar = "tabBar"
    static let driveStopButton = "driveStopButton"
    static let dropMarkerButton = "dropMarkerButton"
    /// The live Drive map (full bleed down to the top of the tab band, behind Drop a marker and Stop).
    static let liveMap = "liveMap"
    /// North Up / Follow toggle on the live Drive map (badge N or F; value "North up" / "Follow").
    static let mapOrientation = "mapOrientation"
    /// The live Elapsed / Distance / Ghost (or waiting) card below the navigation bar.
    static let driveHUD = "driveHUD"
    /// The Drive / Walk/Run / Track picker shown while the center tab is held.
    static let modeHoldOverlay = "modeHoldOverlay"
    /// The big Start button of the idle Drive card (route, free and track cards alike).
    static let driveStartButton = "driveStartButton"
    static let historyDriveRow = "historyDriveRow"
    static let driveDetailSegments = "driveDetailSegments"
    /// The AdMob banner slot on History, Routes, Plan and the after-session summary (hidden while height is 0).
    static let adBanner = "adBanner"
    /// Gear on the Routes tab that opens Settings, the Settings list, and its "Show the tutorial" row.
    static let settingsButton = "settingsButton"
    static let settingsScreen = "settingsScreen"
    static let settingsTutorialButton = "settingsTutorialButton"
    /// The first-launch tutorial and its Skip / Next buttons.
    static let tutorial = "tutorial"
    static let tutorialSkip = "tutorialSkip"
    static let tutorialNext = "tutorialNext"

    /// One per tab button: "tab.history", "tab.plan", "tab.drive", "tab.markers", "tab.routes".
    static func tab(_ tab: RootTab) -> String { "tab." + tab.rawValue }

    /// One per tab root: "root.history", "root.plan", "root.drive", "root.markers", "root.routes". UI tests scope
    /// list queries to the on-screen root so they do not swipe a parked (10,000 pt off-screen) sibling.
    static func tabRoot(_ tab: RootTab) -> String { "root." + tab.rawValue }

    /// One per tutorial card: "tutorialCard.0" ... "tutorialCard.3".
    static func tutorialCard(_ index: Int) -> String { "tutorialCard.\(index)" }

    static var all: [String] {
        [tabBar, driveStopButton, dropMarkerButton, liveMap, mapOrientation, driveHUD, modeHoldOverlay, driveStartButton, historyDriveRow,
         driveDetailSegments, adBanner, settingsButton, settingsScreen, settingsTutorialButton, tutorial, tutorialSkip, tutorialNext]
            + RootTab.allCases.map(tab) + RootTab.allCases.map(tabRoot) + Tutorial.cards.map { tutorialCard($0.id) }
    }
}
