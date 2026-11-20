import XCTest
@testable import GhostLane

final class LayoutMetricsTests: XCTestCase {
    func testPillSitsLowOnAHomeIndicatorPhone() {
        // 34 pt home-indicator safe area: padding goes negative so the pill reaches into it.
        XCTAssertEqual(TabBarPlacement.bottomPadding(safeAreaBottom: 34), -16)
        XCTAssertEqual(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 34), 18)
        // The old fixed 8 pt padding left 8 + 34 = 42 pt under the pill.
        XCTAssertLessThan(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 34), 42 - 20)
    }

    func testPillOnAPhoneWithoutAHomeIndicator() {
        XCTAssertEqual(TabBarPlacement.bottomPadding(safeAreaBottom: 0), 12)
        XCTAssertEqual(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: 0), 12)
        XCTAssertEqual(TabBarPlacement.bottomPadding(safeAreaBottom: -5), 12, "never trusts a negative inset")
    }

    func testPillNeverEndsBelowTheScreenEdge() {
        for safe in stride(from: 0.0, through: 60.0, by: 1.0) {
            XCTAssertGreaterThanOrEqual(TabBarPlacement.pillBottomToScreenEdge(safeAreaBottom: safe), 12)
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
        XCTAssertEqual(DriveScreenBudget.tabBand, 66 + 8 - 16)
    }

    func testSharedStrokeAndRoundButtonSize() {
        XCTAssertEqual(DriveControlMetrics.chromeStrokeWidth, 1)
        XCTAssertEqual(DriveControlMetrics.roundButtonSize, 44)
        XCTAssertGreaterThan(DriveDetailLayout.scrollBottomMargin, 0)
        XCTAssertLessThanOrEqual(DriveControlMetrics.titleVerticalPadding, 4)
    }
}
