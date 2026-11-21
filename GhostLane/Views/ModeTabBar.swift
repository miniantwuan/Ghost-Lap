import SwiftUI
import UIKit

/// Bottom safe-area inset of the key window (home indicator), read from UIKit so it does not depend on where
/// the SwiftUI view sits. 0 before a window exists or on a phone with a home button.
enum DeviceSafeArea {
    @MainActor static var bottom: CGFloat {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }
}

/// Layout of the docked tab band and the floating glass pill inside it.
///
/// Original custom bar (`c93fee4`) was a real bottom `safeAreaInset` with `Theme.background`
/// extending to the screen edge, icons 20/22 pt, labels 10 pt. The first pill restyle (`abcba7d`)
/// used 16 pt side margins and a 62 pt capsule; `5fc9ac1` matched the native iOS 26 pill at
/// 24 pt side margins (system is about 20–25 pt). This bar keeps that iOS 26 pill (Anthony's
/// 8:30 screenshot) at 66 pt tall, in an opaque `Theme.background` band so content never
/// scrolls under or around it:
/// - `sideMargin` 24 pt
/// - `topGap` 8 pt between ads / Drop a marker and the top of the band
/// - `bottomPadding` = `TabBarPlacement.bandBottomPadding` (positive; the pill ends 20 pt above the screen edge,
///   clear of the home indicator). RootView stacks the band UNDER the tab roots in a VStack, so its height is a
///   real layout height that every tab respects.
/// - capsule height 66 pt (`itemHeight` 54 + `verticalInset` 6 × 2)
/// - one `Capsule` for glass/material, stroke, and clipping (uniform corners)
/// - selected highlight is concentric: inner radius = pillHeight/2 − verticalInset
/// - center-tab Walk/Run label is "Walk" (`AppMode.tabTitle`); see `TabBarLabelLayout`
enum ModeTabBarMetrics {
    static let sideMargin = CGFloat(DriveControlMetrics.sideMargin)
    static let topGap = CGFloat(TabBarPlacement.topGap)
    static let itemHeight: CGFloat = 54
    static let verticalInset: CGFloat = 6
    static var pillHeight: CGFloat { itemHeight + verticalInset * 2 }
    static var cornerRadius: CGFloat { pillHeight / 2 }
    static var innerCornerRadius: CGFloat { cornerRadius - verticalInset }
    static let chipHeight: CGFloat = 52
    /// Padding under the pill, measured from the screen edge (RootView ignores the bottom container safe area,
    /// so the band is laid out down to the edge). Always positive: the band's height is honest.
    @MainActor static var bottomPadding: CGFloat {
        CGFloat(TabBarPlacement.bandBottomPadding(safeAreaBottom: Double(DeviceSafeArea.bottom)))
    }
    /// The band's real layout height from the screen edge (top gap + pill + bottom padding).
    @MainActor static var bandHeight: CGFloat {
        CGFloat(TabBarPlacement.bandHeight(safeAreaBottom: Double(DeviceSafeArea.bottom)))
    }
    /// The mode picker's bottom edge above the screen edge (just above the band).
    @MainActor static var pickerBottomOffset: CGFloat {
        CGFloat(TabBarPlacement.pickerBottomOffset(safeAreaBottom: Double(DeviceSafeArea.bottom)))
    }
}

/// Chip frames in the tab bar's named coordinate space, for the long-press slide-to-pick gesture.
/// (`onGeometryChange` is iOS 18, so this uses GeometryReader + PreferenceKey.)
struct ModeChipFramesKey: PreferenceKey {
    static let defaultValue: [AppMode: CGRect] = [:]
    static func reduce(value: inout [AppMode: CGRect], nextValue: () -> [AppMode: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Floating glass capsule in an opaque bottom band. A plain tap on any item (including the center)
/// selects that tab. A long-press (~0.4 s) on the center item shows the mode picker as a small capsule
/// just above the band (overlay, so the bar's height never jumps) and releasing on a chip picks that
/// mode. The Button action after a completed hold is ignored (`TabHoldMachine`). VoiceOver gets
/// "Switch to Drive" / "Switch to Walk/Run" / "Switch to Track". RootView no longer uses a system
/// TabView; this view is the bottom row of RootView's VStack. The picker itself (`ModePickerOverlay`) is drawn
/// by RootView as a top-level overlay, so no band, clip or ZStack order can hide it.
///
/// Inputs are PLAIN VALUES computed by RootView on every render (selected tab, displayed mode, hold phase), and every
/// action is a closure back into RootView, which owns the state (tab, mode, hold machine, chip frames) and reads it
/// live when the closure runs. No @Binding and no captured chip frames. In the 52333be and 58fa944 simulator runs the
/// bar kept showing Drive selected and a hold-and-slide never committed (no chip ever highlighted) while RootView's
/// content followed the tab: both are what a bar body stuck at its first render looks like (selection .drive, chip
/// frames empty, because the picker is an `if` and reports its frames only after a hold starts). Plain values plus
/// closures make the bar re-render with RootView every time, and the hold no longer depends on the bar's copy of the
/// frames. A DEBUG probe (`debugBarState`) reports what this body last saw.
struct ModeTabBar: View {
    /// The selected root tab, as RootView renders its content.
    let selected: RootTab
    /// The center tab's mode: the running session's mode, or the selected app mode.
    let mode: AppMode
    let sessionActive: Bool
    /// Center-tab hold state (for the pressed look and haptics).
    let holdPhase: TabHoldMachine.Phase
    let highlightedChip: AppMode?
    var onSelectTab: (RootTab) -> Void
    /// The center Button's tap (RootView drops it right after a completed hold).
    var onCenterTap: () -> Void
    /// Every hold-gesture event; RootView runs `TabHoldMachine` with its live chip frames and commits the mode.
    var onHoldEvent: (TabHoldMachine.Event) -> Void
    /// The long press ended without completing (a short tap).
    var onHoldTrackingEnded: () -> Void
    var onSelectMode: (AppMode) -> Void

    @GestureState private var trackingHold = false

    /// Coordinate space shared by the hold gesture and the picker chips. RootView declares it.
    static let space = "modeTabBar"

    /// The running session's mode, or the selected app mode.
    static func displayedMode(sessionActive: Bool, sessionMode: AppMode, modeRaw: String) -> AppMode {
        sessionActive ? sessionMode : AppMode.selected(raw: modeRaw,
                                                       legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }

    private var pickerVisible: Bool { holdPhase == .holding }

    var body: some View {
        pill
            .padding(.horizontal, ModeTabBarMetrics.sideMargin)
            .padding(.top, ModeTabBarMetrics.topGap)
            .padding(.bottom, ModeTabBarMetrics.bottomPadding)
            .frame(maxWidth: .infinity)
            .background(Theme.background.ignoresSafeArea(edges: .bottom))
            .sensoryFeedback(.selection, trigger: highlightedChip) { _, new in new != nil }
            .sensoryFeedback(.impact(weight: .light), trigger: pickerVisible)
            .animation(.easeOut(duration: 0.18), value: pickerVisible)
            .accessibilityElement(children: .contain)
            #if DEBUG
            .background(alignment: .topLeading) { debugProbe }
            #endif
    }

    #if DEBUG
    /// UI tests only (`-uitest-demo`): what THIS body saw, so a failing run shows whether the bar re-rendered.
    @ViewBuilder private var debugProbe: some View {
        if UITestLaunch.isUITest {
            UITestDebugProbe.element(
                id: UITestDebugProbe.barID,
                label: "bar.tab=\(selected.rawValue) bar.mode=\(mode.rawValue) bar.hold=\(holdPhase) "
                    + "bar.renders=\(UITestDebugProbe.countBarRender())")
        }
    }
    #endif

    private var pill: some View {
        HStack(spacing: 0) {
            tabButton(.history, title: "History", systemImage: "chart.xyaxis.line")
            tabButton(.plan, title: "Plan", systemImage: "clock.arrow.circlepath")
            centerTab
            tabButton(.markers, title: "Markers", systemImage: "mappin.and.ellipse")
            tabButton(.routes, title: "Routes", systemImage: "map.fill")
        }
        .padding(.vertical, ModeTabBarMetrics.verticalInset)
        .padding(.horizontal, 4)
        .frame(minHeight: ModeTabBarMetrics.pillHeight)
        .tabBarGlassChrome()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.tabBar)
    }

    private func tabButton(_ item: RootTab, title: String, systemImage: String) -> some View {
        let selected = TabBarHighlight.isHighlighted(item, selected: self.selected)
        return Button {
            onSelectTab(item)
        } label: {
            tabLabel(title: title, systemImage: systemImage, selected: selected, emphasized: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(AccessibilityID.tab(item))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// A real Button so a short tap always selects the Drive tab. The hold is a simultaneous gesture; after
    /// a completed hold `consumeTapSuppression()` drops the Button action.
    private var centerTab: some View {
        let selected = TabBarHighlight.isHighlighted(.drive, selected: self.selected)
        return Button {
            onCenterTap()
        } label: {
            tabLabel(title: mode.tabTitle, systemImage: mode.systemImage, selected: selected, emphasized: true)
                .opacity(holdPhase == .pressing ? 0.85 : 1)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(holdGesture)
        .onChange(of: trackingHold) { _, tracking in
            // Long-press cancelled before the sequence ended (a short tap): clear .pressing so the
            // next gesture starts clean. A completed hold already went back to .idle in onEnded.
            if !tracking { onHoldTrackingEnded() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.tab(.drive))
        .accessibilityLabel(mode.title)
        .accessibilityHint(sessionActive
                           ? "Current mode. Mode can't be changed while a session is running."
                           : "Opens the \(mode.title) tab. Use the actions to switch Drive, Walk/Run or Track.")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelectTab(.drive) }
        .accessibilityAction(named: Text(AppMode.drive.switchActionName)) { onSelectMode(.drive) }
        .accessibilityAction(named: Text(AppMode.onFoot.switchActionName)) { onSelectMode(.onFoot) }
        .accessibilityAction(named: Text(AppMode.track.switchActionName)) { onSelectMode(.track) }
    }

    private func tabLabel(title: String, systemImage: String, selected: Bool, emphasized: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: emphasized ? 22 : 20, weight: selected || emphasized ? .semibold : .regular))
                .symbolRenderingMode(.hierarchical)
            Text(title)
                .font(.system(size: CGFloat(TabBarLabelLayout.fontSize), weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(CGFloat(TabBarLabelLayout.minimumScale))
        }
        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        .padding(.horizontal, CGFloat(TabBarLabelLayout.capsuleHorizontalPadding))
        .frame(maxWidth: .infinity, minHeight: ModeTabBarMetrics.itemHeight)
        // Concentric with the outer Capsule: item height is already inset by verticalInset,
        // so a Capsule here has radius itemHeight/2 = outer radius − verticalInset.
        .background {
            if selected {
                Capsule()
                    .fill(Color.black.opacity(0.42))
                    .padding(.horizontal, 2)
            }
        }
        .contentShape(Capsule())
    }

    private var holdGesture: some Gesture {
        LongPressGesture(minimumDuration: TabHoldMachine.holdDuration)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .onChanged { value in
                // TabHoldMachine ignores events that do not apply to its phase (a repeated pressBegan or
                // holdReached), so every update can simply be forwarded.
                switch value {
                case .first(true):
                    onHoldEvent(.pressBegan)
                case .second(true, let drag):
                    onHoldEvent(.pressBegan)
                    onHoldEvent(.holdReached)
                    if let drag {
                        onHoldEvent(.dragged(to: drag.location))
                    }
                default:
                    break
                }
            }
            .updating($trackingHold) { _, state, _ in
                state = true
            }
            .onEnded { value in
                let point: CGPoint?
                if case .second(true, let drag) = value {
                    point = drag?.location
                } else {
                    point = nil
                }
                onHoldEvent(.released(at: point))
            }
    }
}

/// The Drive / Walk/Run / Track picker shown while the center tab is held. RootView draws it as a top-level
/// overlay above everything (not inside the band, which is where 23af9f5 lost it), just above the band, and only
/// puts it in the view tree while the hold is active (`if`, not opacity), so it does not exist before the hold or
/// after the release. Chip frames are measured as soon as it appears; releasing removes it and clears them.
struct ModePickerOverlay: View {
    let hold: TabHoldMachine
    let mode: AppMode

    var body: some View {
        picker
            .allowsHitTesting(false)
    }

    private var picker: some View {
        HStack(spacing: 6) {
            ForEach(AppMode.allCases) { chip in
                pickerChip(chip)
            }
        }
        .padding(6)
        .tabBarGlassChrome()
        .padding(.horizontal, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.modeHoldOverlay)
    }

    private func pickerChip(_ chip: AppMode) -> some View {
        let highlighted = hold.highlighted == chip
        let current = chip == mode
        return VStack(spacing: 3) {
            Image(systemName: chip.systemImage)
                .font(.system(size: 18, weight: .semibold))
            Text(chip.title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(highlighted ? Theme.onAccent : Theme.textPrimary)
        .frame(maxWidth: .infinity, minHeight: ModeTabBarMetrics.chipHeight, maxHeight: ModeTabBarMetrics.chipHeight)
        .background(
            highlighted ? Theme.accent : Color.black.opacity(current ? 0.35 : 0.18),
            in: Capsule())
        .scaleEffect(highlighted ? 1.05 : 1)
        .accessibilityLabel(chip.title)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ModeChipFramesKey.self,
                                       value: [chip: proxy.frame(in: .named(ModeTabBar.space))])
            }
        )
    }
}

/// Liquid Glass chrome for the tab pill and the mode-picker capsule.
///
/// `glassEffect` needs the iOS 26 SDK (Xcode 26, Swift 6.2). Codemagic is `xcode: latest`.
/// The compiler gate keeps older Xcode from seeing the new API; the availability check
/// keeps the material fallback on iOS 17–18. One `Capsule` is used for the effect, the
/// stroke, and clipping so the corners stay uniform.
extension View {
    @ViewBuilder
    func tabBarGlassChrome() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            self
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        } else {
            self.tabBarMaterialChrome()
        }
        #else
        self.tabBarMaterialChrome()
        #endif
    }

    func tabBarMaterialChrome() -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .background(Theme.background.opacity(0.28), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            .clipShape(Capsule())
    }
}
