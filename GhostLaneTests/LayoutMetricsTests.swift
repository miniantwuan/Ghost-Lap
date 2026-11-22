import XCTest
@testable import GhostLane

final class LayoutMetricsTests: XCTestCase {
    func testBandIsAnHonestPositiveHeightOnAHomeIndicatorPhone() {
        XCTAssertEqual(TabBarPlacement.bandBottomPadding(safeAreaBottom: 34), 20)
        XCTAssertEqual(TabBarPlacement.bandHeight(safeAreaBottom: 34), 8 + 66 + 20)
        XCTAssertEqual(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 34), 20)
        // Clear of the home indicator (about 13 pt), lower than cd3c01e's 8 + 34 = 42 pt.
        XCTAssertGreaterThan(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 34), 13)
        XCTAssertLessThan(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 34), 42)
    }

    func testBandWithoutAHomeIndicator() {
        XCTAssertEqual(TabBarPlacement.bandBottomPadding(safeAreaBottom: 0), 12)
        XCTAssertEqual(TabBarPlacement.bandHeight(safeAreaBottom: 0), 8 + 66 + 12)
    }

    func testPaddingIsNeverNegativeAndTheBandAlwaysCoversThePill() {
        for safe in stride(from: -5.0, through: 60.0, by: 1.0) {
            XCTAssertGreaterThan(TabBarPlacement.bandBottomPadding(safeAreaBottom: safe), 0)
            XCTAssertGreaterThanOrEqual(TabBarPlacement.bandHeight(safeAreaBottom: safe), TabBarPlacement.pillHeight + TabBarPlacement.topGap)
        }
    }

    func testModePickerSitsAboveTheBand() {
        for safe in [0.0, 34.0] {
            XCTAssertGreaterThan(TabBarPlacement.pickerBottomOffset(safeAreaBottom: safe),
                                 TabBarPlacement.bandHeight(safeAreaBottom: safe))
        }
    }

    func testCornerButtonsAreAtLeastTheMinimumHitTarget() {
        XCTAssertGreaterThanOrEqual(DriveControlMetrics.controlSize, DriveControlMetrics.minHitTarget)
        XCTAssertEqual(DriveControlMetrics.minHitTarget, 44)
        XCTAssertEqual(DriveControlMetrics.stopHeight, DriveControlMetrics.controlSize)
        XCTAssertEqual(DriveControlMetrics.markerHeight, DriveControlMetrics.controlSize)
        XCTAssertGreaterThanOrEqual(DriveControlMetrics.stopMinWidth, DriveControlMetrics.minHitTarget)
        XCTAssertLessThan(DriveControlMetrics.controlSize, 56, "smaller than the old full-width 56 pt buttons")
    }

    func testCornerRowLeavesTheBottomLeftForTheMapsAttribution() {
        // The Apple Maps logo plus Legal is about 90 pt wide at the bottom-left; the corner row must leave room.
        let row = DriveControlMetrics.cornerRowWidth(markerVisible: true)
        XCTAssertEqual(row, 52 + 8 + 96 + 16)
        XCTAssertLessThan(DriveControlMetrics.cornerRowWidth(markerVisible: false), row)
        XCTAssertGreaterThan(DriveControlMetrics.attributionRoom(screenWidth: 375), 150)
        XCTAssertEqual(DriveControlMetrics.bottomStackHeight, 52 + 8 * 2, "one row plus the gaps")
    }

    func testMapStillHasRoomOnA61InchPhoneWithMarkerAndStop() {
        // 844 pt screen: leaves a usable map between the stats card and the marker button (rule 6.17).
        XCTAssertGreaterThan(DriveScreenBudget.mapHeight, 300)
        XCTAssertEqual(DriveScreenBudget.tabBand, 66 + 8 + 20)
    }

    func testSharedStrokeAndRoundButtonSize() {
        XCTAssertEqual(DriveControlMetrics.chromeStrokeWidth, 1)
        XCTAssertEqual(DriveControlMetrics.roundButtonSize, 44)
        XCTAssertGreaterThan(DriveDetailLayout.scrollBottomMargin, 0)
        // The Drive title row is as tall as the inline navigation bar of the other tabs (44 pt, the gear's row), which
        // DriveScreenBudget already assumes, and the map still has room.
        XCTAssertEqual(DriveControlMetrics.titleRowHeight, DriveControlMetrics.roundButtonSize)
        XCTAssertEqual(DriveControlMetrics.titleRowHeight, DriveScreenBudget.titleBar)
        XCTAssertGreaterThan(DriveScreenBudget.mapHeight, 300)
    }
}
