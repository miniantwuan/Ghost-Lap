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

    func testStopIsTheSameWidthAsThePill() {
        XCTAssertEqual(DriveControlMetrics.sideMargin, TabBarLabelLayout.sideMargin)
        XCTAssertEqual(DriveControlMetrics.sideMargin, 24)
        XCTAssertEqual(DriveControlMetrics.stopWidth(screenWidth: 390), 342)
        // Pill width on 390 pt: 390 - 24 * 2 (its items fill that width).
        XCTAssertEqual(DriveControlMetrics.stopWidth(screenWidth: 390), TabBarLabelLayout.screenWidth6_1 - TabBarLabelLayout.sideMargin * 2)
    }

    func testStopAndMarkerAreNormalButtonsThatDoNotOverlap() {
        XCTAssertEqual(DriveControlMetrics.stopHeight, 56)
        XCTAssertEqual(DriveControlMetrics.markerHeight, 56)
        XCTAssertEqual(DriveControlMetrics.bottomStackHeight, 56 + 8 + 56, "marker, gap, Stop")
        XCTAssertGreaterThan(DriveControlMetrics.stackSpacing, 0, "a gap between the two buttons")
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
        XCTAssertLessThanOrEqual(DriveControlMetrics.titleVerticalPadding, 4)
    }
}
