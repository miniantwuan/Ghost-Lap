import Foundation

/// When the Drop a marker control is visible. The button lives in DriveView, but the rule is
/// shared so a second floating control cannot come back on another tab.
///
/// Shown only during an active session that allows markers (Drive), and only on the Drive tab. A free drive
/// (no route) is a Drive-mode session like any other, so it shows the button too.
/// Hidden on the idle Drive screen, on every other tab, and during a walk/run or track session
/// (`ActivityMode.allowsMarkers` is Drive only).
enum MarkerDropVisibility {
    static func showsButton(sessionActive: Bool, allowsMarkers: Bool, tab: RootTab) -> Bool {
        sessionActive && allowsMarkers && tab == .drive
    }

    /// Same rule from the running session itself (`ActiveDriveState.mode`), so the view cannot pass a stale
    /// idle mode: `nil` = no session. Route or free drive makes no difference; only the session's mode does.
    static func showsButton(session: ActiveDriveState?, tab: RootTab) -> Bool {
        showsButton(sessionActive: session != nil, allowsMarkers: session?.mode.allowsMarkers ?? false, tab: tab)
    }
}

/// Width math for the selected-tab inner capsule on a 6.1" phone (390 pt wide).
///
/// Available for the five items: 390 − 24 pt side margins × 2 − 8 pt pill padding = 334 pt,
/// so each item slot is 66.8 pt. A content-sized capsule with 12 pt padding on each side
/// can hold a 10 pt semibold label of at most 42.8 pt (66.8 − 24). "Walk/Run" at a
/// conservative 7 pt/glyph is 56 pt, plus 24 pt padding = 80 pt, which does not fit even
/// if scaled to the 0.85 minimum (68 pt). The center-tab label is therefore shortened to
/// "Walk" (`AppMode.tabTitle`); the picker, VoiceOver, and the rest of the app still say
/// "Walk/Run". "Drive", "Walk", and "Track" all fit at full size with even 12 pt padding.
enum TabBarLabelLayout {
    static let screenWidth6_1: Double = 390
    static let sideMargin: Double = 24
    static let pillHorizontalPadding: Double = 8
    static let itemCount: Double = 5
    /// Comfortable horizontal padding inside the selected inner capsule, each side.
    static let capsuleHorizontalPadding: Double = 12
    static let fontSize: Double = 10
    static let minimumScale: Double = 0.85
    /// Conservative average glyph width for SF Pro 10 pt semibold (W is ~8.6 pt).
    static let conservativeGlyphWidth: Double = 7

    static var itemSlotWidth: Double {
        (screenWidth6_1 - sideMargin * 2 - pillHorizontalPadding) / itemCount
    }

    static func capsuleWidth(label: String, scale: Double = 1) -> Double {
        Double(label.count) * conservativeGlyphWidth * scale + capsuleHorizontalPadding * 2
    }

    static func fitsComfortably(_ label: String) -> Bool {
        capsuleWidth(label: label) <= itemSlotWidth
    }
}
