import Foundation

/// Where the floating tab pill sits relative to the bottom of the screen.
///
/// The pill lives in a RootView `safeAreaInset`, which is laid out ABOVE the home-indicator safe area, so a
/// plain 8 pt bottom padding left the pill about 8 + 34 = 42 pt above the screen edge and a ~50 pt empty dark
/// band under it (Anthony's drive-detail screenshot). The padding is now `gap - safeAreaBottom`: negative on a
/// phone with a home indicator, so the pill drops into that safe area and ends `gapFromScreenEdge` above the
/// screen edge, like the native iOS 26 floating bar. The opaque band behind it still extends to the screen edge.
enum TabBarPlacement {
    /// Pill bottom to the screen edge on a phone with a home indicator.
    static let gapFromScreenEdge: Double = 18
    /// Pill bottom to the screen edge when there is no home indicator (safe area 0).
    static let gapWithoutHomeIndicator: Double = 12

    /// Bottom padding for the band's content (negative = the pill reaches into the bottom safe area).
    static func bottomPadding(safeAreaBottom: Double) -> Double {
        let safe = max(0, safeAreaBottom)
        return (safe > 0 ? gapFromScreenEdge : gapWithoutHomeIndicator) - safe
    }

    /// Distance from the pill's bottom edge to the screen edge for a given safe area.
    static func pillBottomToScreenEdge(safeAreaBottom: Double) -> Double {
        max(0, safeAreaBottom) + bottomPadding(safeAreaBottom: safeAreaBottom)
    }
}

/// Shared sizes for the live Drive screen, tied to the tab pill so the controls line up.
enum DriveControlMetrics {
    /// Side margin of the tab pill (`ModeTabBarMetrics.sideMargin` is built from this, so there is one number).
    static let sideMargin: Double = TabBarLabelLayout.sideMargin
    /// Stop button height: a normal large button, not the ~120 pt it rendered at.
    static let stopHeight: Double = 56
    /// Drop a marker button height (same width and margins as Stop and the pill).
    static let markerHeight: Double = 56
    /// Gap between the marker button and Stop, and between the stack and the band above the pill.
    static let stackSpacing: Double = 8
    /// Light outer stroke shared by the stats card and the round map buttons (color is `Theme.cardStroke`).
    static let chromeStrokeWidth: Double = 1
    /// Vertical padding around the compact "Drive" title row that replaces the 44 pt navigation bar.
    static let titleVerticalPadding: Double = 2
    /// Round map buttons (More, orientation) and toolbar icon circles.
    static let roundButtonSize: Double = 44

    /// Width of the Stop button on a screen `screenWidth` wide: the same as the pill.
    static func stopWidth(screenWidth: Double) -> Double { screenWidth - sideMargin * 2 }

    /// Height of the bottom stack above the tab band while a drive runs: Drop a marker, a gap, Stop.
    static var bottomStackHeight: Double { markerHeight + stackSpacing + stopHeight }
}

/// Vertical budget of the live Drive screen on a 6.1" phone (844 pt tall) with a drive running, so the map
/// keeps room (rule 6.17: nothing clipped, nothing behind the bar).
enum DriveScreenBudget {
    static let screenHeight: Double = 844
    static let safeTop: Double = 59
    static let titleBar: Double = 44
    static let safeBottom: Double = 34
    static let pillHeight: Double = 66
    static let bandTopGap: Double = 8
    /// Stats card and top buttons.
    static let statsRow: Double = 100

    static var tabBand: Double { pillHeight + bandTopGap + TabBarPlacement.bottomPadding(safeAreaBottom: safeBottom) }

    /// Height left for the map between the stats card and the Drop a marker button.
    static var mapHeight: Double {
        screenHeight - safeTop - titleBar - safeBottom - tabBand - statsRow - DriveControlMetrics.bottomStackHeight
    }
}

/// Drive detail (History > a drive) scroll layout.
enum DriveDetailLayout {
    /// Extra room under the last row (Segments) inside the scroll view, which already ends at the top of the tab
    /// band. Keeps the row clear of the band and the ad banner.
    static let scrollBottomMargin: Double = 12
}
