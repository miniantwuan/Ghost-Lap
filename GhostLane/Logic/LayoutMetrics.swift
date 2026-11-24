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

/// Shared sizes for the live Drive screen.
///
/// Drop a marker and Stop are two compact buttons side by side in the live map's bottom-right corner (marker first,
/// then Stop), transparent over the map and above the tab band. The map has no content margins, so MapKit keeps the
/// Apple Maps logo and Legal link at its default bottom-left, clear of the buttons (Anthony: stop moving the logo).
enum DriveControlMetrics {
    /// Side margin of the tab pill (`ModeTabBarMetrics.sideMargin` is built from this, so there is one number).
    static let sideMargin: Double = TabBarLabelLayout.sideMargin
    /// Height (and the marker's width) of the corner buttons. Above Apple's 44 pt minimum hit target.
    static let controlSize: Double = 52
    /// Apple's minimum hit target; `controlSize` must never go below it.
    static let minHitTarget: Double = 44
    /// Stop is a capsule with its label, at least this wide (the marker is a `controlSize` circle).
    static let stopMinWidth: Double = 96
    static var stopHeight: Double { controlSize }
    static var markerHeight: Double { controlSize }
    /// Gap between the two corner buttons, and between them and the band below.
    static let stackSpacing: Double = 8
    /// Inset of the corner buttons from the screen's right edge.
    static let cornerInset: Double = 16
    /// Light outer stroke shared by the stats card and the round map buttons (color is `Theme.cardStroke`).
    static let chromeStrokeWidth: Double = 1
    /// Round map buttons (More, orientation) and toolbar icon circles.
    static let roundButtonSize: Double = 44

    /// Height the corner buttons take above the tab band (one row plus the gaps above and below).
    static var bottomStackHeight: Double { controlSize + stackSpacing * 2 }

    /// Width of the corner row from the right edge: marker, gap, Stop, inset. The rest of the bottom edge (the
    /// Apple Maps logo and Legal link at the bottom-left) stays clear.
    static func cornerRowWidth(markerVisible: Bool) -> Double {
        (markerVisible ? controlSize + stackSpacing : 0) + stopMinWidth + cornerInset
    }

    /// Room left at the bottom-left for MapKit's attribution on a screen `screenWidth` wide.
    static func attributionRoom(screenWidth: Double) -> Double {
        screenWidth - cornerRowWidth(markerVisible: true)
    }
}

/// Horizontal chip rows (route chips, marker filters, marker tags): one shared `ChipRow` whose content starts and
/// ends `screenMargin` from the screen edge, so the first chip lines up with the cards and the row scrolls edge to
/// edge with nothing clipped at either end.
enum ChipRowMetrics {
    static let screenMargin: Double = 16
    static let spacing: Double = 8
}

/// Bottom content margin of every scrolling tab root (History, Plan, Routes, Markers, idle Drive). Their scroll views
/// already end at the top of the tab band (RootView's VStack); this margin lets the last row scroll fully clear of the
/// band with a little room, instead of ending flush against it.
enum TabRootScrollMetrics {
    static let bottomMargin: Double = 16
}

/// Markers tab: the map is a fixed sister of the list, not a scrolling header. It has to stay
/// short enough that the filter chips, the note, a recurring-pattern card, the Recent Markers
/// header and at least one row are visible at rest on both 6.1" and 6.9" phones (the tab band
/// already sits below this stack in RootView).
enum MarkersMapLayout {
    static let minHeight: Double = 240
    static let maxHeight: Double = 300
    static let fraction: Double = 0.36
    /// Chips (two rows) + note + pattern section + Recent Markers header + one row + padding.
    static let reservedBelowMap: Double = 420

    static func height(containerHeight: Double) -> Double {
        let desired = min(maxHeight, max(minHeight, containerHeight * fraction))
        let available = max(minHeight, containerHeight - reservedBelowMap)
        return min(desired, available)
    }
}

/// Vertical budget of the live Drive screen on a 6.1" phone (844 pt tall) with a drive running, so the map
/// keeps room (rule 6.17: nothing clipped, nothing behind the bar).
enum DriveScreenBudget {
    static let screenHeight: Double = 844
    static let safeTop: Double = 59
    /// Height of the system inline navigation bar (the same bar Drive now shares with History, Plan, Markers, Routes).
    static let titleBar: Double = 44
    static let safeBottom: Double = 34
    /// Stats card and top buttons.
    static let statsRow: Double = 100

    /// The band from the screen edge (it already covers the home-indicator area).
    static var tabBand: Double { TabBarPlacement.bandHeight(safeAreaBottom: safeBottom) }

    /// Height left for the map between the stats card and the Drop a marker button.
    static var mapHeight: Double {
        screenHeight - safeTop - titleBar - tabBand - statsRow - DriveControlMetrics.bottomStackHeight
    }
}

/// Drive detail (History > a drive) scroll layout.
enum DriveDetailLayout {
    /// Extra room under the last row (Segments) inside the scroll view, which already ends at the top of the tab
    /// band. Keeps the row clear of the band and the ad banner.
    static let scrollBottomMargin: Double = 12
}
