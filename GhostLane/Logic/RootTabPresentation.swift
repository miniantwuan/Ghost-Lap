import Foundation

/// Which root tab the user sees. RootView keeps every tab mounted (to keep each NavigationStack, scroll position and
/// the Drive tab's sheets alive), so "hidden" has to be something the renderer cannot get wrong.
///
/// On the Codemagic simulator run (7540dc0) the Drive root stayed on top of History, Routes, Plan and Markers: opacity,
/// hit-testing and accessibility-hidden alone did not take it off the screen (it is a NavigationStack with a hidden
/// navigation bar). So an inactive root is also moved far off screen: geometry is always honored, and nothing there
/// can draw over or take touches from the selected tab. Exactly one root is visible for any selection.
enum RootTabPresentation {
    /// Horizontal offset, in points, that parks an inactive root outside any screen.
    static let hiddenOffset: Double = 10_000

    static func isVisible(_ item: RootTab, selected: RootTab) -> Bool { item == selected }

    static func visibleTabs(selected: RootTab) -> [RootTab] {
        RootTab.allCases.filter { isVisible($0, selected: selected) }
    }

    /// The x offset of a root: 0 for the selected tab, `hiddenOffset` for every other one.
    static func xOffset(for item: RootTab, selected: RootTab) -> Double {
        isVisible(item, selected: selected) ? 0 : hiddenOffset
    }
}

/// Which tab button the pill highlights (teal icon and label, dark capsule, `.isSelected` trait): only the button of
/// the selected tab, never Drive by default. The highlight and the visible root come from the one `tab` selection.
enum TabBarHighlight {
    static func isHighlighted(_ item: RootTab, selected: RootTab) -> Bool { item == selected }

    static func highlighted(selected: RootTab) -> [RootTab] {
        RootTab.allCases.filter { isHighlighted($0, selected: selected) }
    }
}
