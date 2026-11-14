import SwiftUI

/// Chip frames, in the start button's named coordinate space, for hit-testing the slide-to-pick gesture.
/// (GeometryReader + PreferenceKey: `onGeometryChange` is iOS 18.)
struct ModeChipFramesKey: PreferenceKey {
    static let defaultValue: [ActivityMode: CGRect] = [:]
    static func reduce(value: inout [ActivityMode: CGRect], nextValue: () -> [ActivityMode: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// The Drive tab's start button with its mode picker (docs/modes.md).
/// - Tap: starts the selected mode, as before.
/// - Long-press (0.35 s): Drive / Walk / Run chips fan out above the button (Track greyed out, "Soon"). Slide onto a
///   chip (light selection haptic on each new chip) and lift to pick it. Lifting anywhere else cancels.
/// - The small chip to the right opens the same choice as a Menu (no gesture needed), and VoiceOver gets one named
///   action per mode.
struct ModeStartButton: View {
    @Binding var modeRaw: String
    let onStart: (ActivityMode) -> Void

    struct PickState: Equatable {
        var pressing = false
        var active = false
        var highlighted: ActivityMode?
    }

    @GestureState private var pick = PickState()
    @State private var chipFrames: [ActivityMode: CGRect] = [:]

    private static let space = "modeStartButton"
    private static let chipHeight: CGFloat = 58
    private static let chipGap: CGFloat = 10

    private var mode: ActivityMode { ActivityMode.selected(raw: modeRaw) }

    var body: some View {
        HStack(spacing: 10) {
            startSurface
            modeMenu
        }
    }

    // MARK: Start button + gesture

    private var startSurface: some View {
        Label("Start \(mode.title.lowercased())", systemImage: mode.systemImage)
            .font(.headline)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .opacity(pick.pressing && !pick.active ? 0.85 : 1)
            .scaleEffect(pick.active ? 0.97 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(alignment: .top) {
                chipRow
            }
            .coordinateSpace(.named(Self.space))
            .onPreferenceChange(ModeChipFramesKey.self) { chipFrames = $0 }
            .gesture(pickGesture.exclusively(before: TapGesture().onEnded { onStart(mode) }))
            .sensoryFeedback(.selection, trigger: pick.highlighted) { _, new in new != nil }
            .animation(.easeOut(duration: 0.18), value: pick.active)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Start \(mode.title.lowercased())")
            .accessibilityHint("Long press and slide to choose Drive, Walk or Run, or use the mode button.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onStart(mode) }
            .accessibilityAction(named: Text("Drive mode")) { select(.drive) }
            .accessibilityAction(named: Text("Walk mode")) { select(.walk) }
            .accessibilityAction(named: Text("Run mode")) { select(.run) }
    }

    private var pickGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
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
                guard case .second(true, let drag?) = value,
                      let chosen = ModePickerHitTest.mode(at: drag.location, frames: chipFrames) else { return }
                select(chosen)
            }
    }

    /// Always laid out (so frames are known before the long press ends) but invisible and never hit-testable until
    /// the long press fires. Sits ABOVE the button, inside the Ready card: never under the tab bar, never clipped.
    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(ActivityMode.allCases) { chipMode in
                chip(chipMode)
            }
        }
        .padding(6)
        .background(Theme.background.opacity(0.96), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .offset(y: -(Self.chipHeight + 12 + Self.chipGap))
        .opacity(pick.active ? 1 : 0)
        .scaleEffect(pick.active ? 1 : 0.85, anchor: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func chip(_ chipMode: ActivityMode) -> some View {
        let highlighted = pick.highlighted == chipMode
        let current = chipMode == mode
        return VStack(spacing: 3) {
            Image(systemName: chipMode.systemImage)
                .font(.system(size: 18, weight: .semibold))
            Text(chipMode.isSelectable ? chipMode.title : "Soon")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(highlighted ? Theme.onAccent : (chipMode.isSelectable ? Theme.textPrimary : Theme.textSecondary))
        .frame(maxWidth: .infinity, minHeight: Self.chipHeight, maxHeight: Self.chipHeight)
        .background(
            highlighted ? Theme.accent : Theme.card,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(current && !highlighted ? Theme.accent : Color.clear, lineWidth: 1.5)
        )
        .opacity(chipMode.isSelectable ? 1 : 0.45)
        .scaleEffect(highlighted ? 1.06 : 1)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ModeChipFramesKey.self,
                                       value: [chipMode: proxy.frame(in: .named(Self.space))])
            }
        )
    }

    // MARK: Accessible alternative

    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: menuSelection) {
                ForEach(ActivityMode.allCases.filter(\.isSelectable)) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
            Button {} label: {
                Label("Track (Soon)", systemImage: ActivityMode.track.systemImage)
            }
            .disabled(true)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: 17, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Theme.textPrimary)
            .frame(width: 60, height: 60)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            )
        }
        .accessibilityLabel("Mode, \(mode.title)")
        .accessibilityHint("Choose Drive, Walk or Run.")
    }

    private var menuSelection: Binding<ActivityMode> {
        Binding(get: { mode }, set: { select($0) })
    }

    private func select(_ newMode: ActivityMode) {
        guard newMode.isSelectable else { return }
        modeRaw = newMode.rawValue
    }
}
