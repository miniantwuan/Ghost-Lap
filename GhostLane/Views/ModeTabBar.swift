import SwiftUI

/// Tab tags for `TabView(selection:)`. Internal names stay independent of the user-facing labels (Plan, Markers).
enum RootTab: Hashable {
    case history, plan, drive, markers, routes
}

/// Chip frames in the tab bar's named coordinate space, for the long-press slide-to-pick gesture.
/// (`onGeometryChange` is iOS 18, so this uses GeometryReader + PreferenceKey.)
struct ModeChipFramesKey: PreferenceKey {
    static let defaultValue: [AppMode: CGRect] = [:]
    static func reduce(value: inout [AppMode: CGRect], nextValue: () -> [AppMode: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Custom bottom bar: a plain tap on the center item opens Drive, a long-press (~0.4 s) shows the mode picker
/// above the bar (slide or tap to pick, with a selection haptic). The center icon and label follow the current
/// app mode. VoiceOver gets "Switch to Drive" / "Switch to Walk/Run" / "Switch to Track" actions. The system
/// tab bar is hidden (`toolbar(.hidden, for: .tabBar)`) so this is the only bar; it sits in a bottom
/// `safeAreaInset` and does not cover the ad banner or the report button.
struct ModeTabBar: View {
    @Binding var tab: RootTab
    @Binding var modeRaw: String
    var sessionActive: Bool
    var sessionMode: AppMode

    struct PickState: Equatable {
        var pressing = false
        var active = false
        var highlighted: AppMode?
    }

    @GestureState private var pick = PickState()
    @State private var heldOpen = false
    @State private var chipFrames: [AppMode: CGRect] = [:]

    private static let space = "modeTabBar"
    private static let chipHeight: CGFloat = 58
    private static let pressDuration: Double = 0.4

    private var mode: AppMode {
        // While a session is running the tab shows that session's mode (switching is blocked).
        sessionActive ? sessionMode : AppMode.selected(raw: modeRaw,
                                                       legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }

    private var pickerVisible: Bool { pick.active || heldOpen }

    var body: some View {
        VStack(spacing: 8) {
            if pickerVisible { chipRow }
            tabRow
        }
        .padding(.top, pickerVisible ? 8 : 6)
        .padding(.bottom, 2)
        .frame(minHeight: 50)
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.cardStroke).frame(height: 1).accessibilityHidden(true) }
        .coordinateSpace(.named(Self.space))
        .onPreferenceChange(ModeChipFramesKey.self) { chipFrames = $0 }
        .sensoryFeedback(.selection, trigger: pick.highlighted) { _, new in new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: pickerVisible)
        .animation(.easeOut(duration: 0.18), value: pickerVisible)
        .accessibilityElement(children: .contain)
    }

    private var tabRow: some View {
        HStack(spacing: 0) {
            tabButton(.history, title: "History", systemImage: "chart.xyaxis.line")
            tabButton(.plan, title: "Plan", systemImage: "clock.arrow.circlepath")
            centerTab
            tabButton(.markers, title: "Markers", systemImage: "mappin.and.ellipse")
            tabButton(.routes, title: "Routes", systemImage: "map.fill")
        }
    }

    private func tabButton(_ item: RootTab, title: String, systemImage: String) -> some View {
        let selected = tab == item
        return Button {
            heldOpen = false
            tab = item
        } label: {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: selected ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var centerTab: some View {
        let selected = tab == .drive
        return VStack(spacing: 2) {
            Image(systemName: mode.systemImage)
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
            Text(mode.title)
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
        .opacity(pick.pressing && !pick.active ? 0.85 : 1)
        .gesture(pickGesture.exclusively(before: TapGesture().onEnded {
            heldOpen = false
            tab = .drive
        }))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode.title)
        .accessibilityHint(sessionActive
                           ? "Current mode. Mode can’t be changed while a session is running."
                           : "Opens the \(mode.title) tab. Use the actions to switch Drive, Walk/Run or Track.")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { tab = .drive }
        .accessibilityAction(named: Text(AppMode.drive.switchActionName)) { select(.drive) }
        .accessibilityAction(named: Text(AppMode.onFoot.switchActionName)) { select(.onFoot) }
        .accessibilityAction(named: Text(AppMode.track.switchActionName)) { select(.track) }
    }

    private var pickGesture: some Gesture {
        LongPressGesture(minimumDuration: Self.pressDuration)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .updating($pick) { value, state, _ in
                switch value {
                case .first(let pressing):
                    state.pressing = pressing
                case .second(true, let drag):
                    state.pressing = true
                    state.active = true
                    state.highlighted = drag.flatMap { ModePickerHitTest.mode(at: $0.location, frames: chipFrames) }
                default:
                    break
                }
            }
            .onEnded { value in
                if case .second(true, let drag?) = value,
                   let chosen = ModePickerHitTest.mode(at: drag.location, frames: chipFrames) {
                    select(chosen)
                    heldOpen = false
                } else {
                    // Lifted without a chip: keep the picker open so a tap on a chip still works.
                    heldOpen = true
                }
            }
    }

    /// Sits above the tab row, inside the bar's inset (never under the home indicator, never clipped).
    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(AppMode.allCases) { chip in
                chipButton(chip)
            }
        }
        .padding(6)
        .background(Theme.background.opacity(0.98), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
    }

    private func chipButton(_ chip: AppMode) -> some View {
        let highlighted = pick.highlighted == chip
        let current = chip == mode
        return Button {
            select(chip)
            heldOpen = false
        } label: {
            VStack(spacing: 3) {
                Image(systemName: chip.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                Text(chip.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(highlighted ? Theme.onAccent : Theme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: Self.chipHeight, maxHeight: Self.chipHeight)
            .background(highlighted ? Theme.accent : Theme.card,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(current && !highlighted ? Theme.accent : Color.clear, lineWidth: 1.5)
            )
            .scaleEffect(highlighted ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        .disabled(sessionActive)
        .accessibilityLabel(chip.title)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ModeChipFramesKey.self,
                                       value: [chip: proxy.frame(in: .named(Self.space))])
            }
        )
    }

    private func select(_ newMode: AppMode) {
        guard !sessionActive else { return }
        modeRaw = newMode.rawValue
        heldOpen = false
    }
}
