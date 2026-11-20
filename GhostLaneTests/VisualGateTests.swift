import Foundation
import XCTest
@testable import GhostLane

/// The accessibility identifiers and DEBUG launch arguments the GhostLaneUITests visual gate relies on.
final class VisualGateTests: XCTestCase {
    func testIdentifiersAreUniqueAndNonEmpty() {
        let ids = AccessibilityID.all
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains(where: \.isEmpty))
    }

    func testRequiredIdentifiers() {
        XCTAssertEqual(AccessibilityID.tabBar, "tabBar")
        XCTAssertEqual(AccessibilityID.driveStopButton, "driveStopButton")
        XCTAssertEqual(AccessibilityID.dropMarkerButton, "dropMarkerButton")
        XCTAssertEqual(AccessibilityID.modeHoldOverlay, "modeHoldOverlay")
    }

    func testEveryTabHasItsOwnIdentifier() {
        let tabs = RootTab.allCases.map(AccessibilityID.tab)
        XCTAssertEqual(Set(tabs).count, RootTab.allCases.count)
        XCTAssertTrue(tabs.allSatisfy { $0.hasPrefix("tab.") })
        XCTAssertEqual(AccessibilityID.tab(.drive), "tab.drive")
    }

    #if DEBUG
    func testFreeDriveNeedsTheDemoStore() {
        XCTAssertFalse(UITestLaunch.isDemo([]))
        XCTAssertTrue(UITestLaunch.isDemo(["app", "-uitest-demo"]))
        XCTAssertFalse(UITestLaunch.wantsFreeDrive(["-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsFreeDrive(["-uitest-demo", "-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsModePicker(["-uitest-show-mode-picker"]))
    }

    func testDemoFixesMoveEastOncePerSecond() {
        let now = Date()
        let a = UITestDemoData.freeDriveFix(index: 0, now: now)
        let b = UITestDemoData.freeDriveFix(index: 1, now: now)
        XCTAssertGreaterThan(b.longitude, a.longitude)
        XCTAssertEqual(a.latitude, b.latitude, accuracy: 1e-12)
        let meters = (b.longitude - a.longitude) * UITestDemoData.metersPerDegreeLon
        XCTAssertEqual(meters, 15, accuracy: 0.01)
        XCTAssertLessThanOrEqual(a.horizontalAccuracy ?? .infinity, 10)
    }

    func testDemoBreadcrumbsEndAtTheRouteEnd() {
        let crumbs = UITestDemoData.breadcrumbs(seconds: 60, speed: 12)
        let end = UITestDemoData.end(seconds: 60, speed: 12)
        XCTAssertEqual(crumbs.count, 61)
        XCTAssertEqual(crumbs.last!.lon, end.longitude, accuracy: 1e-9)
    }
    #endif
}
