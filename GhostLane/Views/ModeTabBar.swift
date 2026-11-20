import SwiftUI

/// Layout of the floating tab pill (used by `RootView` for the clear bottom inset).
/// Sized to match the iOS 26 Liquid Glass system tab bar:
/// - `sideMargin` 24 pt (the system floating bar sits about 20–25 pt from the screen edges)
/// - `bottomFloat` 8 pt above the home-indicator inset
/// - `topGap` 8 pt between ads / Drop a marker and the top of the pill
/// - capsule height 62 pt (`itemHeight` 52 + `verticalInset` 5 × 2)
/// - SF Symbols 20 pt (22 pt on the center item), labels 10 pt medium.
///   The selected inner capsule is sized to its content with 12 pt side padding.
///   The center-tab Walk/Run label is shortened to "Walk" (`AppMode.tabTitle`); see `TabBarLabelLayout`.
enum ModeTabBarMetrics {
    static let sideMargin: CGFloat = 24
    static let bottomFloat: CGFloat = 8
    static let topGap: CGFloat = 8
    static let itemHeight: CGFloat = 52
    static let verticalInset: CGFloat = 5
    static var pillHeight: CGFloat { itemHeight + verticalInset * 2 }
    /// Height reserved below scroll content, above the home indicator (pill + floats).
    static var insetHeight: CGFloat { pillHeight + bottomFloat + topGap }
}

/// Chip frames in the tab bar's named coordinate space, for the long-press slide-to-pick gesture.
/// (`onGeometryChange` is iOS 18, so this uses GeometryReader + PreferenceKey.)
struct ModeChipFramesKey: PreferenceKey {
    static let defaultValue: [AppMode: CGRect] = [:]
    static func reduce(value: inout [AppMode: CGRect], nextValue: () -> [AppMode: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Floating capsule tab bar. A plain tap on any item (including the center) selects that tab. A long-press
/// (~0.4 s) on the center item shows the mode picker as a small capsule just above the pill (overlay, so the
/// bar's height never jumps) and releasing on a chip picks that mode. The Button action after a completed hold
/// is ignored (`TabHoldMachine`). VoiceOver gets "Switch to Drive" / "Switch to Walk/Run" / "Switch to Track".
/// RootView no longer uses a system TabView; this bar is the only tab bar, overlaid on a clear
/// `safeAreaInset` of `insetHeight`.
struct ModeTabBar: View {
    @Binding var tab: RootTab
    @Binding var modeRaw: String
    var sessionActive: Bool
    var sessionMode: AppMode

    @State private var hold = TabHoldMachine()
    @State private var chipFrames: [AppMode: CGRect] = [:]
    @GestureState private var trackingHold = false
    @Namespace private var tabNS

    private static let space = "modeTabBar"
    private static let chipHeight: CGFloat = 52
    private static let pickerGap: CGFloat = 10

    private var mode: AppMode {
        sessionActive ? sessionMode : AppMode.selected(raw: modeRaw,
                                                       legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }

    var body: some View {
        pill
            .overlay(alignment: .top) {
                picker
                    .offset(y: -(Self.chipHeight + 12 + Self.pickerGap))
                    .opacity(hold.pickerVisible ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(!hold.pickerVisible)
            }
            .coordinateSpace(.named(Self.space))
            .onPreferenceChange(ModeChipFramesKey.self) { chipFrames = $0 }
            .sensoryFeedback(.selection, trigger: hold.highlighted) { _, new in new != nil }
            .sensoryFeedback(.impact(weight: .light), trigger: hold.pickerVisible)
            .animation(.easeOut(duration: 0.18), value: hold.pickerVisible)
            .animation(.easeInOut(duration: 0.2), value: tab)
            .accessibilityElement(children: .contain)
    }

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
    }

    private func tabButton(_ item: RootTab, title: String, systemImage: String) -> some View {
        let selected = tab == item
        return Button {
            tab = item
        } label: {
            tabLabel(title: title, systemImage: systemImage, selected: selected, emphasized: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// A real Button so a short tap always selects the Drive tab. The hold is a simultaneous gesture; after
    /// a completed hold `consumeTapSuppression()` drops the Button action.
    private var centerTab: some View {
        let selected = tab == .drive
        return Button {
            if hold.consumeTapSuppression() { return }
            tab = .drive
        } label: {
            tabLabel(title: mode.tabTitle, systemImage: mode.systemImage, selected: selected, emphasized: true)
                .opacity(hold.phase == .pressing ? 0.85 : 1)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(holdGesture)
        .onChange(of: trackingHold) { _, tracking in
            // Long-press cancelled before the sequence ended (a short tap): clear .pressing so the
            // next gesture starts clean. A completed hold already went back to .idle in onEnded.
            if !tracking, hold.phase == .pressing {
                _ = hold.handle(.cancelled, frames: chipFrames)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode.title)
        .accessibilityHint(sessionActive
                           ? "Current mode. Mode can't be changed while a session is running."
                           : "Opens the \(mode.title) tab. Use the actions to switch Drive, Walk/Run or Track.")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { tab = .drive }
        .accessibilityAction(named: Text(AppMode.drive.switchActionName)) { select(.drive) }
        .accessibilityAction(named: Text(AppMode.onFoot.switchActionName)) { select(.onFoot) }
        .accessibilityAction(named: Text(AppMode.track.switchActionName)) { select(.track) }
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
        // Content-sized capsule with even 12 pt side padding, then centered in the equal-width slot.
        .padding(.horizontal, CGFloat(TabBarLabelLayout.capsuleHorizontalPadding))
        .padding(.vertical, 2)
        .background {
            if selected {
                Capsule()
                    .fill(Color.black.opacity(0.42))
                    .matchedGeometryEffect(id: "selected-tab", in: tabNS)
            }
        }
        .frame(maxWidth: .infinity, minHeight: ModeTabBarMetrics.itemHeight)
        .contentShape(Capsule())
    }

    private var holdGesture: some Gesture {
        LongPressGesture(minimumDuration: TabHoldMachine.holdDuration)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .onChanged { value in
                switch value {
                case .first(true):
                    if hold.phase == .idle {
                        _ = hold.handle(.pressBegan, frames: chipFrames)
                    }
                case .second(true, let drag):
                    if hold.phase == .pressing || hold.phase == .idle {
                        if hold.phase == .idle {
                            _ = hold.handle(.pressBegan, frames: chipFrames)
                        }
                        _ = hold.handle(.holdReached, frames: chipFrames)
                    }
                    if let drag {
                        _ = hold.handle(.dragged(to: drag.location), frames: chipFrames)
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
                apply(hold.handle(.released(at: point), frames: chipFrames))
            }
    }

    /// Always laid out (so chip frames exist before the finger moves) but invisible and not hit-testable until
    /// the hold fires. Overlay, not a row in the bar, so the reserved inset never jumps.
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
        .frame(maxWidth: .infinity, minHeight: Self.chipHeight, maxHeight: Self.chipHeight)
        .background(
            highlighted ? Theme.accent : Color.black.opacity(current ? 0.35 : 0.18),
            in: Capsule())
        .scaleEffect(highlighted ? 1.05 : 1)
        .accessibilityLabel(chip.title)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ModeChipFramesKey.self,
                                       value: [chip: proxy.frame(in: .named(Self.space))])
            }
        )
    }

    private func apply(_ outcome: TabHoldMachine.Outcome) {
        if case .commit(let mode) = outcome { select(mode) }
    }

    private func select(_ newMode: AppMode) {
        guard !sessionActive else { return }
        modeRaw = newMode.rawValue
    }
}

/// Liquid Glass chrome for the tab pill and the mode-picker capsule.
///
/// `glassEffect` needs the iOS 26 SDK (Xcode 26, Swift 6.2). Codemagic is `xcode: latest`.
/// The compiler gate keeps older Xcode from seeing the new API; the availability check
/// keeps the material fallback on iOS 17–18. The selected-tab inner capsule stays a
/// darker fill (a second glass layer did not read clearly inside the pill).
extension View {
    @ViewBuilder
    func tabBarGlassChrome() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: Capsule())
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
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }
}
