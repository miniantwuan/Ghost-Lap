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

    func testStartButtonHasAStableIdentifier() {
        XCTAssertEqual(AccessibilityID.driveStartButton, "driveStartButton")
        XCTAssertTrue(AccessibilityID.all.contains(AccessibilityID.driveStartButton))
    }

    /// The pill highlights exactly the selected tab, whatever the mode, hold or demo state (52333be showed Drive
    /// highlighted over every other tab).
    func testPillHighlightsExactlyTheSelectedTab() {
        for selected in RootTab.allCases {
            XCTAssertEqual(TabBarHighlight.highlighted(selected: selected), [selected])
            for item in RootTab.allCases {
                XCTAssertEqual(TabBarHighlight.isHighlighted(item, selected: selected), item == selected)
            }
        }
        for selected in RootTab.allCases where selected != .drive {
            XCTAssertFalse(TabBarHighlight.isHighlighted(.drive, selected: selected),
                           "Drive is not highlighted while \(selected) is selected")
        }
        XCTAssertTrue(TabBarHighlight.isHighlighted(.drive, selected: .drive))
    }

    /// Shipped map layout: Stop ends `attributionClearance` above the band so MapKit's logo and Legal link (at the
    /// map's bottom edge) stay visible; the DEBUG M1 experiment keeps the normal 8 pt.
    func testAttributionClearanceUnderStop() {
        XCTAssertGreaterThanOrEqual(DriveControlMetrics.attributionClearance, 28)
        XCTAssertEqual(DriveControlMetrics.stackBottomPadding(attributionBelowStop: true),
                       DriveControlMetrics.attributionClearance)
        XCTAssertEqual(DriveControlMetrics.stackBottomPadding(attributionBelowStop: false), DriveControlMetrics.stackSpacing)
        XCTAssertEqual(DriveControlMetrics.controlsHeight(markerVisible: true, bottomPadding: 8)
                       - DriveControlMetrics.controlsHeight(markerVisible: false, bottomPadding: 8),
                       DriveControlMetrics.markerHeight + DriveControlMetrics.stackSpacing, accuracy: 1e-9)
        XCTAssertGreaterThan(DriveScreenBudget.mapHeight, 250, "the live map still has room on a 6.1-inch phone")
        XCTAssertGreaterThan(TabRootScrollMetrics.bottomMargin, 0)
    }

    /// One shared model for the content and the bar: selection, center tap after a hold, hold-and-slide with the chip
    /// frames reported by the picker, and the saved mode.
    func testAppShellStateSelectionHoldAndMode() {
        var shell = AppShellState()
        XCTAssertEqual(shell.tab, .drive)
        shell.selectTab(.history)
        XCTAssertEqual(shell.tab, .history)
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .drive, "a plain center tap opens Drive")

        shell.selectTab(.plan)
        shell.reportChipFrame(.drive, CGRect(x: 40, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.onFoot, CGRect(x: 150, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.track, CGRect(x: 260, y: 710, width: 100, height: 52))
        XCTAssertEqual(shell.chipFrames.count, 3)
        XCTAssertNil(shell.handleHold(.pressBegan))
        XCTAssertNil(shell.handleHold(.holdReached))
        XCTAssertTrue(shell.hold.pickerVisible)
        XCTAssertNil(shell.handleHold(.dragged(to: CGPoint(x: 200, y: 736))))
        XCTAssertEqual(shell.hold.highlighted, .onFoot)
        XCTAssertEqual(shell.handleHold(.released(at: CGPoint(x: 200, y: 736))), .onFoot)
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .plan, "the Button tap right after a completed hold is dropped")
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .drive)

        // A short press that never reaches the hold goes back to idle.
        shell.handleHold(.pressBegan)
        shell.holdTrackingEnded()
        XCTAssertEqual(shell.hold.phase, .idle)
    }

    /// The exact event stream ModeTabBar forwards for a hold and slide onto Walk/Run commits Walk/Run when the machine
    /// gets the chip frames, and commits nothing with empty frames (what a bar with stale frames produced in 58fa944).
    func testForwardedHoldAndSlideCommitsWithLiveFrames() {
        let frames: [AppMode: CGRect] = [
            .drive: CGRect(x: 40, y: 710, width: 100, height: 52),
            .onFoot: CGRect(x: 150, y: 710, width: 100, height: 52),
            .track: CGRect(x: 260, y: 710, width: 100, height: 52),
        ]
        func run(_ frames: [AppMode: CGRect]) -> TabHoldMachine.Outcome {
            var hold = TabHoldMachine()
            hold.handle(.pressBegan, frames: frames)                       // .first(true)
            hold.handle(.pressBegan, frames: frames)                       // .second(true, nil)
            hold.handle(.holdReached, frames: frames)
            hold.handle(.pressBegan, frames: frames)                       // .second(true, drag)
            hold.handle(.holdReached, frames: frames)
            hold.handle(.dragged(to: CGPoint(x: 200, y: 736)), frames: frames)
            return hold.handle(.released(at: CGPoint(x: 200, y: 736)), frames: frames)
        }
        XCTAssertEqual(run(frames), .commit(.onFoot))
        XCTAssertEqual(run([:]), .hidePicker)
    }

    func testLiveMapHasAStableIdentifier() {
        XCTAssertEqual(AccessibilityID.liveMap, "liveMap")
        XCTAssertTrue(AccessibilityID.all.contains(AccessibilityID.liveMap))
    }

    /// 7540dc0 showed the Drive root over History, Routes, Plan and Markers: for every selection exactly one root is
    /// on screen and every other root is parked far off screen.
    func testExactlyOneRootIsVisibleForEverySelection() {
        for selected in RootTab.allCases {
            XCTAssertEqual(RootTabPresentation.visibleTabs(selected: selected), [selected])
            for item in RootTab.allCases {
                let x = RootTabPresentation.xOffset(for: item, selected: selected)
                if item == selected {
                    XCTAssertEqual(x, 0)
                } else {
                    XCTAssertGreaterThanOrEqual(x, 5_000, "\(item) must be parked off screen while \(selected) is selected")
                }
            }
        }
    }

    func testDriveIsNotVisibleWhileAnotherTabIsSelected() {
        for selected in RootTab.allCases where selected != .drive {
            XCTAssertFalse(RootTabPresentation.isVisible(.drive, selected: selected))
        }
        XCTAssertTrue(RootTabPresentation.isVisible(.drive, selected: .drive))
    }

    #if DEBUG
    func testDemoDrivesAreOnTheSameDayTypeAsNowOnAnyDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Every weekday of one week, at midday and just after midnight: the Drive card's prediction needs a pool.
        for day in 0..<7 {
            for hour in [0, 12, 23] {
                let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 15 + day, hour: hour, minute: 30))!
                for index in 0..<4 {
                    let departure = UITestDemoData.departure(now: now, index: index, calendar: calendar)
                    XCTAssertLessThan(departure, now)
                    XCTAssertEqual(calendar.component(.weekday, from: departure), calendar.component(.weekday, from: now))
                    XCTAssertEqual(DayType.of(departure, calendar: calendar), DayType.of(now, calendar: calendar))
                }
            }
        }
    }

    func testDemoDrivesGivePredictionOnASaturday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 13, minute: 54))!
        let drives = (0..<4).map { i -> DriveRecord in
            let departure = UITestDemoData.departure(now: saturday, index: i, calendar: calendar)
            return DriveRecord(departure: departure, duration: 360 + Double(i) * 10)
        }
        let engine = PredictionEngine(drives: drives, calendar: calendar)
        XCTAssertNotNil(engine.predictDuration(departingAt: saturday))
    }

    func testFreeDriveNeedsTheDemoStore() {
        XCTAssertFalse(UITestLaunch.isDemo([]))
        XCTAssertTrue(UITestLaunch.isDemo(["app", "-uitest-demo"]))
        XCTAssertFalse(UITestLaunch.wantsFreeDrive(["-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsFreeDrive(["-uitest-demo", "-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsModePicker(["-uitest-show-mode-picker"]))
    }

    func testHoldLingerIsADemoOnlyArgumentWithAPositiveValue() {
        let arg = "-uitest-hold-linger-ms"
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds([]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds([arg, "1500"]), "needs -uitest-demo")
        XCTAssertEqual(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "1500"]), 1500)
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg]), "value missing")
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "abc"]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "0"]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "-5"]))
        XCTAssertEqual(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "999999"]), 10_000, "capped")
    }

    func testBarAndMapExperimentsAreDemoOnlyArguments() {
        XCTAssertEqual(UITestLaunch.barVariant([]), .observable)
        XCTAssertEqual(UITestLaunch.barVariant(["-uitest-bar-variant", "B"]), .observable, "needs -uitest-demo")
        XCTAssertEqual(UITestLaunch.barVariant(["-uitest-demo", "-uitest-bar-variant", "B"]), .safeAreaInset)
        XCTAssertEqual(UITestLaunch.barVariant(["-uitest-demo", "-uitest-bar-variant", "c"]), .noGestureState)
        XCTAssertEqual(UITestLaunch.barVariant(["-uitest-demo", "-uitest-bar-variant", "Z"]), .observable)
        XCTAssertEqual(UITestLaunch.barVariant(["-uitest-demo", "-uitest-bar-variant"]), .observable)
        XCTAssertEqual(UITestLaunch.mapVariant(["-uitest-demo"]), .clearanceBelowStop)
        XCTAssertEqual(UITestLaunch.mapVariant(["-uitest-demo", "-uitest-map-variant", "M1"]), .contentMargins)
        XCTAssertEqual(UITestLaunch.mapVariant(["-uitest-map-variant", "M1"]), .clearanceBelowStop)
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
