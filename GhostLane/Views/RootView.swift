import SwiftUI
import SwiftData

/// True when this view is in the currently selected root tab. Hidden tab roots stay in the
/// tree (to keep NavigationStack and scroll state) but must not load ads or start location.
private struct RootTabIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

private struct SelectedRootTabKey: EnvironmentKey {
    static let defaultValue: RootTab = .drive
}

extension EnvironmentValues {
    var rootTabIsActive: Bool {
        get { self[RootTabIsActiveKey.self] }
        set { self[RootTabIsActiveKey.self] = newValue }
    }

    /// The currently selected root tab (for controls that must not appear on hidden tabs).
    var rootTab: RootTab {
        get { self[SelectedRootTabKey.self] }
        set { self[SelectedRootTabKey.self] = newValue }
    }
}

struct RootView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    /// Landing tab stays Drive, even though Drive is now the center (third) tab.
    /// This is also the seam for any future deep link or intent that should open a tab.
    @State private var tab: RootTab = .drive
    /// App-wide mode (Drive / Walk/Run / Track). Empty default so a missing key falls back to the pre-merge
    /// `activityMode` value (`AppMode.selected`).
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""

    /// Center-tab hold state and the picker chips' frames. Kept here (not in ModeTabBar) because the picker is
    /// drawn as a top-level overlay of this view, above everything.
    @State private var hold = TabHoldMachine()
    @State private var chipFrames: [AppMode: CGRect] = [:]
    /// DEBUG UI tests only (`-uitest-hold-linger-ms`): the picker stays up briefly after a real hold ends.
    @State private var lingerPicker = false
    #if DEBUG
    /// UI tests only: the last tab/mode changes, shown by the `debugState` probe.
    @State private var debugLog: [String] = []
    #endif

    private var displayedMode: AppMode {
        ModeTabBar.displayedMode(sessionActive: coordinator.active != nil,
                                 sessionMode: coordinator.sessionMode.appMode, modeRaw: modeRaw)
    }

    private var pickerShown: Bool { hold.pickerVisible || forcePickerVisible || lingerPicker }

    /// DEBUG UI tests only: keep the picker visible for a still screenshot (`-uitest-show-mode-picker`).
    private var forcePickerVisible: Bool {
        #if DEBUG
        return UITestLaunch.showModePicker
        #else
        return false
        #endif
    }

    var body: some View {
        // Custom container only — no system `TabView`, so iOS 26 cannot draw a second Liquid Glass tab bar.
        // A VStack, not a safeAreaInset: the tab roots' frames END at the top of the band, so no screen (Drive's
        // Stop and marker stack, the drive detail's scroll view) depends on an inset propagating through a
        // NavigationStack. The bottom container safe area is ignored on the whole stack, so the band is laid out
        // down to the screen edge with a real, positive height (`TabBarPlacement.bandHeight`).
        VStack(spacing: 0) {
            ZStack {
                tabRoot(.history) { HistoryView() }
                tabRoot(.plan) { PlanView() }
                tabRoot(.drive) { DriveView() }
                tabRoot(.markers) { MarkersView() }
                tabRoot(.routes) { RoutesView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.rootTab, tab)

            ModeTabBar(selected: tab,
                       mode: displayedMode,
                       sessionActive: coordinator.active != nil,
                       holdPhase: hold.phase,
                       highlightedChip: hold.highlighted,
                       onSelectTab: { tab = $0 },
                       onCenterTap: { centerTabTapped() },
                       onHoldEvent: { handleHold($0) },
                       onHoldTrackingEnded: { holdTrackingEnded() },
                       onSelectMode: { selectMode($0) })
        }
        .background(Theme.background)
        // The hold picker is a top-level overlay above everything (tabs and band), bottom-aligned just above the
        // band. Nothing clips it; it is invisible until the hold fires and hidden again on release.
        .overlay(alignment: .bottom) {
            // In the tree only while held (or forced for a screenshot): an `if`, not opacity, so it does not exist
            // before the hold or after the release.
            ZStack {
                if pickerShown {
                    ModePickerOverlay(hold: hold, mode: displayedMode)
                        .padding(.horizontal, ModeTabBarMetrics.sideMargin)
                        .padding(.bottom, ModeTabBarMetrics.pickerBottomOffset)
                        .transition(.opacity)
                        .zIndex(100)
                }
            }
            .animation(.easeOut(duration: 0.18), value: pickerShown)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .coordinateSpace(.named(ModeTabBar.space))
        .onPreferenceChange(ModeChipFramesKey.self) { chipFrames = $0 }
        .onAppear {
            SegmentCleanup.run(in: modelContext)
            coordinator.setPresence(Self.presence(scenePhase))
            // First launch: show the system When In Use prompt. requestPermissions() is a no-op after that.
            if LocationAccessPolicy.shouldRequestOnLaunch(coordinator.authState), !Self.isUITest {
                coordinator.requestPermissions()
            }
            #if DEBUG
            UITestHarness.startIfRequested(coordinator: coordinator)
            #endif
        }
        .onChange(of: hold.pickerVisible) { wasVisible, isVisible in
            #if DEBUG
            // A hold just ended (the picker WAS shown because of a real hold): linger for UI tests. A tap never gets here.
            if isVisible {
                lingerPicker = false
            } else if wasVisible, let ms = UITestLaunch.holdLingerMs {
                lingerPicker = true
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { lingerPicker = false }
            }
            #endif
        }
        .onChange(of: scenePhase) { _, newPhase in
            coordinator.setPresence(Self.presence(newPhase))
        }
        .onChange(of: modeRaw) {
            coordinator.selectedModeChanged()
        }
        #if DEBUG
        .onChange(of: tab) { old, new in
            debugLog = UITestDebugProbe.appending("tab \(old.rawValue)->\(new.rawValue)", to: debugLog)
        }
        .onChange(of: modeRaw) { old, new in
            debugLog = UITestDebugProbe.appending("mode \(old)->\(new)", to: debugLog)
        }
        .overlay(alignment: .topLeading) { debugProbe }
        #endif
    }

    #if DEBUG
    /// UI tests only (`-uitest-demo`): RootView's own state and the recent tab/mode changes, next to the bar's probe.
    @ViewBuilder private var debugProbe: some View {
        if UITestLaunch.isUITest {
            UITestDebugProbe.element(
                id: UITestDebugProbe.rootID,
                label: "root.tab=\(tab.rawValue) root.mode=\(displayedMode.rawValue) root.hold=\(hold.phase) "
                    + "chipFrames=\(chipFrames.count) root.renders=\(UITestDebugProbe.countRootRender()) "
                    + "log=\(debugLog.joined(separator: ","))")
        }
    }
    #endif

    // MARK: Tab bar actions (the bar gets plain values and these closures; the state lives here)

    private func centerTabTapped() {
        if hold.consumeTapSuppression() { return }
        tab = .drive
    }

    /// Runs the hold machine with the chip frames as they are NOW (read from state when the event arrives).
    private func handleHold(_ event: TabHoldMachine.Event) {
        if case .commit(let mode) = hold.handle(event, frames: chipFrames) {
            selectMode(mode)
        }
    }

    private func holdTrackingEnded() {
        // Long-press cancelled before the sequence ended (a short tap): clear .pressing so the next gesture starts
        // clean. A completed hold already went back to .idle on release.
        if hold.phase == .pressing {
            hold.handle(.cancelled, frames: chipFrames)
        }
    }

    private func selectMode(_ newMode: AppMode) {
        guard coordinator.active == nil else { return }
        modeRaw = newMode.rawValue
    }

    /// UI tests (DEBUG only) skip the launch permission prompt; the workflow grants location with simctl.
    private static var isUITest: Bool {
        #if DEBUG
        return UITestLaunch.isUITest
        #else
        return false
        #endif
    }

    /// Every tab root stays mounted (NavigationStack, scroll and sheet state survive a tab switch). An inactive root
    /// is invisible, not hit-testable, hidden from accessibility AND parked off screen (`RootTabPresentation`): the
    /// Drive root stayed drawn over the other tabs in the 7540dc0 simulator run, so opacity alone is not trusted.
    /// Inactive roots receive `rootTabIsActive == false` so banners do not load off-screen.
    private func tabRoot<Content: View>(_ item: RootTab, @ViewBuilder content: () -> Content) -> some View {
        let active = RootTabPresentation.isVisible(item, selected: tab)
        return content()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .environment(\.rootTabIsActive, active)
            .offset(x: CGFloat(RootTabPresentation.xOffset(for: item, selected: tab)))
            .zIndex(active ? 1 : 0)
    }

    /// `.inactive` is still on screen and must not be reported as away.
    private static func presence(_ phase: ScenePhase) -> AppPresence {
        switch phase {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .active
        }
    }
}

/// Horizontal chips for the currently selected route, shared by Drive, Plan and History.
///
/// On first appearance (and again when the first GPS fix arrives) the chip whose start is nearest
/// the current location is selected (`RouteAutoSelect`). A tap sets `userPickedRoute` for the rest
/// of this scene session so later fixes do not steal the choice.
struct RoutePickerBar: View {
    let routes: [SavedRoute]
    @Binding var selectedID: String
    /// When set, a dashed free-drive chip is the first chip (Drive tab only).
    var freeTitle: String? = nil
    var isFreeSelected: Bool = false
    var onSelectFree: (() -> Void)? = nil
    var onSelectRoute: (() -> Void)? = nil
    @Environment(DriveCoordinator.self) private var coordinator
    @SceneStorage("ghostlane.userPickedRoute") private var userPickedRoute = false

    var body: some View {
        if routes.isEmpty && freeTitle == nil {
            EmptyView()
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let freeTitle {
                        freeChip(freeTitle)
                    }
                    ForEach(routes, id: \.id) { route in
                        chip(route)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .onAppear { applyAutoSelect() }
            .onChange(of: coordinator.lastLocation != nil) { _, hasFix in
                if hasFix { applyAutoSelect() }
            }
        }
    }

    private func freeChip(_ title: String) -> some View {
        Button {
            onSelectFree?()
        } label: {
            Text(title)
                .font(.subheadline.weight(isFreeSelected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isFreeSelected ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minWidth: 44, minHeight: 44)
                .background(isFreeSelected ? Theme.accent.opacity(0.22) : Theme.card, in: Capsule())
                .overlay(Capsule().stroke(isFreeSelected ? Theme.accent : Theme.cardStroke,
                                          style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), no route")
        .accessibilityHint("Times a run with no route. When you stop, it is saved under a matching route or as a new one.")
        .accessibilityAddTraits(isFreeSelected ? .isSelected : [])
    }

    private func chip(_ route: SavedRoute) -> some View {
        let isSelected = !isFreeSelected && route.id == routes.selected(selectedID)?.id
        return Button {
            selectedID = route.id.uuidString
            userPickedRoute = true
            onSelectRoute?()
        } label: {
            Text(route.name)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minWidth: 44, minHeight: 44)
                .background(isSelected ? Theme.accent.opacity(0.22) : Theme.card, in: Capsule())
                .overlay(Capsule().stroke(isSelected ? Theme.accent : Theme.cardStroke, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(route.name)
        .accessibilityHint("Selects this route for Drive, Plan and History")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func applyAutoSelect() {
        // A selected free chip must not be stolen by the nearest-route rule.
        guard !isFreeSelected else { return }
        let candidates = routes.map { RouteAutoSelect.Candidate(id: $0.id, start: $0.start) }
        let current = UUID(uuidString: selectedID)
        let here = coordinator.lastLocation.map { GeoPoint($0.coordinate) }
        if let id = RouteAutoSelect.selectedID(routes: candidates,
                                               currentLocation: here,
                                               currentSelection: current,
                                               userPickedManually: userPickedRoute) {
            selectedID = id.uuidString
        }
    }
}

extension Array where Element == SavedRoute {
    /// The route matching the stored id, or the first route if none matches.
    func selected(_ id: String) -> SavedRoute? {
        first(where: { $0.id.uuidString == id }) ?? first
    }
}
