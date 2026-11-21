import Foundation

/// Where the floating tab pill sits relative to the bottom of the screen, and how tall its band is.
///
/// RootView is a VStack: the tab roots on top, the band below, with the bottom CONTAINER safe area ignored on
/// that VStack. So the band is a real view with a real, positive height measured from the screen edge
/// (`bandHeight`), and every tab root's frame simply ends at the top of the band: nothing relies on a safe-area
/// inset propagating through a NavigationStack, and there is no negative padding (23af9f5 used `gap - safeArea`,
/// which made the band report less height than it drew, and on device the Drive stack slid behind the pill).
/// The pill ends `bandBottomPadding` above the screen edge, clear of the home indicator, like the iOS 26 bar.
enum TabBarPlacement {
    /// Pill bottom to the screen edge on a phone with a home indicator (the indicator is about 13 pt tall).
    static let gapFromScreenEdge: Double = 20
    /// Pill bottom to the screen edge when there is no home indicator (safe area 0).
    static let gapWithoutHomeIndicator: Double = 12
    /// Band space above the pill (between the content above and the pill).
    static let topGap: Double = 8
    /// The pill's height (`ModeTabBarMetrics.pillHeight`: item 54 + inset 6 x 2).
    static let pillHeight: Double = 66
    /// Space between the band's top and the mode picker shown by holding the center tab.
    static let pickerGap: Double = 10

    /// Padding under the pill, measured from the screen edge. Always positive.
    static func bandBottomPadding(safeAreaBottom: Double) -> Double {
        safeAreaBottom > 0 ? gapFromScreenEdge : gapWithoutHomeIndicator
    }

    /// The band's real layout height from the screen edge: top gap + pill + bottom padding.
    static func bandHeight(safeAreaBottom: Double) -> Double {
        topGap + pillHeight + bandBottomPadding(safeAreaBottom: safeAreaBottom)
    }

    /// Distance from the pill's bottom edge to the screen edge.
    static func pillBottomToScreenEdge(safeAreaBottom: Double) -> Double {
        bandBottomPadding(safeAreaBottom: safeAreaBottom)
    }

    /// The mode picker's bottom edge, measured from the screen edge: just above the band.
    static func pickerBottomOffset(safeAreaBottom: Double) -> Double {
        bandHeight(safeAreaBottom: safeAreaBottom) + pickerGap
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

    /// Height of the bottom stack above the tab band while a drive runs: Drop a marker, a gap, Stop. The stack is a
    /// bottom `safeAreaInset` of the live map, inside a tab root whose frame ends at the band, so it can never
    /// reach the pill.
    static var bottomStackHeight: Double { markerHeight + stackSpacing + stopHeight }

    /// Space under Stop on the live Drive screen, above the band. The live map is full bleed (it runs behind Drop a
    /// marker and Stop to the top of the band) and MapKit draws its Apple Maps logo and Legal link at the map's bottom
    /// edge, so Stop stops this far above the band and the attribution stays visible beneath it (Apple requires it).
    /// 08413a1's `.safeAreaPadding` on the Map moved the attribution up but shrank the map's frame by the same amount.
    static let attributionClearance: Double = 34

    /// Bottom padding of the marker + Stop stack.
    static func stackBottomPadding(attributionBelowStop: Bool) -> Double {
        attributionBelowStop ? attributionClearance : stackSpacing
    }

    /// The control stack's laid-out height (Drop a marker when shown, Stop, 8 pt above, `bottomPadding` below). Used by
    /// the DEBUG M1 attribution experiment as its content margin.
    static func controlsHeight(markerVisible: Bool, bottomPadding: Double) -> Double {
        (markerVisible ? markerHeight + stackSpacing : 0) + stopHeight + stackSpacing + bottomPadding
    }
}

/// Bottom content margin of every scrolling tab root (History, Plan, Routes, Markers, idle Drive). Their scroll views
/// already end at the top of the tab band (RootView's VStack); this margin lets the last row scroll fully clear of the
/// band with a little room, instead of ending flush against it.
enum TabRootScrollMetrics {
    static let bottomMargin: Double = 16
}

/// Vertical budget of the live Drive screen on a 6.1" phone (844 pt tall) with a drive running, so the map
/// keeps room (rule 6.17: nothing clipped, nothing behind the bar).
enum DriveScreenBudget {
    static let screenHeight: Double = 844
    static let safeTop: Double = 59
    static let titleBar: Double = 44
    static let safeBottom: Double = 34
    /// Stats card and top buttons.
    static let statsRow: Double = 100

    /// The band from the screen edge (it already covers the home-indicator area).
    static var tabBand: Double { TabBarPlacement.bandHeight(safeAreaBottom: safeBottom) }

    /// Height left for the map between the stats card and the Drop a marker button.
    static var mapHeight: Double {
        screenHeight - safeTop - titleBar - tabBand - statsRow - DriveControlMetrics.bottomStackHeight
            - DriveControlMetrics.stackSpacing - DriveControlMetrics.attributionClearance
    }
}

/// Drive detail (History > a drive) scroll layout.
enum DriveDetailLayout {
    /// Extra room under the last row (Segments) inside the scroll view, which already ends at the top of the tab
    /// band. Keeps the row clear of the band and the ad banner.
    static let scrollBottomMargin: Double = 12
}
