import XCTest
@testable import GhostLane

/// UI walkthrough follow-ups for 833a893 (docs/ui-audit-fixes.md).
final class UIAuditFixesTests: XCTestCase {

    func testWCAGWhiteOnBlackIs21To1() {
        let ratio = ColorContrast.ratio((r: 1, g: 1, b: 1), (r: 0, g: 0, b: 0))
        XCTAssertEqual(ratio, 21, accuracy: 0.01)
    }

    func testReportFillWhiteMeetsAA() {
        let ratio = ColorContrast.ratio(ColorContrast.white, ColorContrast.reportFill)
        XCTAssertEqual(ratio, 6.32, accuracy: 0.02)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
        // Previous fill (Theme.warning) was below AA — the reason we darkened it.
        XCTAssertLessThan(ColorContrast.ratio(ColorContrast.white, ColorContrast.warning), 4.5)
    }

    func testBehindAmberMeetsAAAndIsNotPoliceRed() {
        let ratio = ColorContrast.ratio(ColorContrast.behind, ColorContrast.background)
        XCTAssertEqual(ratio, 11.24, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
        // Distinct from the police/report red (same red channel, much more green).
        XCTAssertGreaterThan(ColorContrast.behind.g - ColorContrast.warning.g, 0.2)
    }

    func testTextSecondaryContrastIsStrongerThanTheOld58PercentWhite() {
        let ratio = ColorContrast.ratio(ColorContrast.textSecondary, ColorContrast.background)
        XCTAssertEqual(ratio, 9.76, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 7)
        let previous = ColorContrast.ratio((r: 0.58, g: 0.58, b: 0.58), ColorContrast.background)
        XCTAssertGreaterThan(ratio, previous)
    }

    func testStartDriveOnAccentMeetsAAOnMintFill() {
        let ratio = ColorContrast.ratio(ColorContrast.onAccent, ColorContrast.accent)
        XCTAssertEqual(ratio, 14.81, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
        // Default white-on-mint label failed AA.
        XCTAssertLessThan(ColorContrast.ratio(ColorContrast.white, ColorContrast.accent), 4.5)
    }

    func testReturnTripDraftSwapsEndsAndNames() {
        let start = GeoPoint(latitude: 40.0, longitude: -74.0)
        let end = GeoPoint(latitude: 40.1, longitude: -74.1)
        let draft = RouteEditPolicy.returnTrip(name: "Home to work",
                                               startLabel: "Home",
                                               endLabel: "Work",
                                               start: start,
                                               end: end,
                                               geofenceRadius: 250,
                                               autoDetect: true)
        XCTAssertEqual(draft.name, "Home to work (return)")
        XCTAssertEqual(draft.startLabel, "Work")
        XCTAssertEqual(draft.endLabel, "Home")
        XCTAssertEqual(draft.start, end)
        XCTAssertEqual(draft.end, start)
        XCTAssertEqual(draft.geofenceRadius, 250)
        XCTAssertTrue(draft.autoDetect)
        // The helper only builds a draft — inserting is the editor's Save step.
    }

    func testReturnTripBlankNameFallsBack() {
        XCTAssertEqual(RouteEditPolicy.returnTripName(from: "  "), "Route (return)")
        XCTAssertEqual(RouteEditPolicy.returnTripName(from: ""), "Route (return)")
        XCTAssertEqual(RouteEditPolicy.returnTripName(from: "Commute"), "Commute (return)")
    }

    func testPoliceSolidFillUsesReportFillNotWarning() {
        // Logic-level RGB: selected Police chrome is reportFill, not Theme.warning.
        XCTAssertEqual(ColorContrast.reportFill.r, 0.72, accuracy: 0.01)
        XCTAssertEqual(ColorContrast.reportFill.g, 0.14, accuracy: 0.01)
        XCTAssertEqual(ColorContrast.reportFill.b, 0.20, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(ColorContrast.white, ColorContrast.reportFill), 4.5)
        XCTAssertLessThan(ColorContrast.ratio(ColorContrast.white, ColorContrast.warning), 4.5)
        XCTAssertLessThan(ColorContrast.ratio(ColorContrast.onAccent, ColorContrast.reportFill), 4.5)
    }
}
