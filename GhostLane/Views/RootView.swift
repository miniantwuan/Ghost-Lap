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
    /// App-wide mode (Drive / Walk/Run / Track). Empty default so a missing key falls back to the pre-merge
    /// `activityMode` value (`AppMode.selected`). Mirrored into `shell.modeRaw` for the bar.
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""

    /// The app shell's one observable model, shared with the tab bar and the hold picker through `.environment`:
    /// selected tab (landing tab Drive, the seam for any future deep link), mode, hold machine and chip frames.
    @State private var shell = AppShellModel(
        modeRaw: UserDefaults.standard.string(forKey: AppMode.storageKey) ?? "",
        defaults: UserDefaults.standard)
    /// The first-launch tutorial: shown once, then never again unless replayed from Settings.
    @AppStorage(Tutorial.seenKey) private var tutorialSeen = false
    /// "Location is off" alert (denied or restricted), at most once per launch.
    @State private var showLocationAlert = false
    @State private var settingsPromptShown = false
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

    private var tutorialShown: Binding<Bool> {
        Binding(
            get: { shell.tutorial.isPresented },
            set: { shown in
                if !shown {
                    shell.finishTutorial()
                    tutorialSeen = true
                }
            })
    }

    /// DEBUG UI tests only: show the tutorial (`-uitest-show-tutorial`); a demo run never shows it otherwise.
    private static var forceTutorial: Bool {
        #if DEBUG
        return UITestLaunch.showTutorial
        #else
        return false
        #endif
    }

    /// Location authorization, decided by `LocationAccessPolicy.launchStep` from the LIVE system status (no stored
    /// "asked" flag, so an update over an older build is treated like a fresh install): request When In Use while
    /// notDetermined, or show the Open Settings alert once per launch when denied or restricted. Never Always.
    private func runLocationStep() {
        coordinator.refreshAuthorization()
        // A sheet (Settings, an editor) would swallow the alert; the Drive tab's own card still explains it.
        guard !shell.showingSettings else { return }
        switch LocationAccessPolicy.launchStep(coordinator.authState,
                                               tutorialShowing: tutorialShown.wrappedValue,
                                               sessionActive: coordinator.active != nil,
                                               isUITest: Self.isUITest,
                                               settingsPromptShown: settingsPromptShown) {
        case .none:
            break
        case .requestWhenInUse:
            coordinator.requestPermissions()
        case .showSettingsPrompt:
            settingsPromptShown = true
            showLocationAlert = true
        }
    }

    private var pickerShown: Bool { shell.hold.pickerVisible || forcePickerVisible || lingerPicker }

    /// DEBUG UI tests only: keep the picker visible for a still screenshot (`-uitest-show-mode-picker`).
    private var forcePickerVisible: Bool {
        #if DEBUG
        return UITestLaunch.showModePicker
        #else
        return false
        #endif
    }

    var body: some View {
        @Bindable var shell = shell
        // Custom container only — no system `TabView`, so iOS 26 cannot draw a second Liquid Glass tab bar.
        // A VStack, not a safeAreaInset: the tab roots' frames END at the top of the band, so no screen (Drive's
        // Stop and marker stack, the drive detail's scroll view) depends on an inset propagating through a
        // NavigationStack. The bottom container safe area is ignored on the whole stack, so the band is laid out
        // down to the screen edge with a real, positive height (`TabBarPlacement.bandHeight`).
        VStack(spacing: 0) {
            tabRoots
            ModeTabBar()
        }
        .background(Theme.background)
        // The hold picker is a top-level overlay above everything (tabs and band), bottom-aligned just above the
        // band. Nothing clips it; it is invisible until the hold fires and hidden again on release.
        .overlay(alignment: .bottom) {
            // In the tree only while held (or forced for a screenshot): an `if`, not opacity, so it does not exist
            // before the hold or after the release.
            ZStack {
                if pickerShown {
                    ModePickerOverlay(hold: shell.hold, mode: displayedMode)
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
        // One invalidation source for the content, the bar and the picker.
        .environment(shell)
        .onAppear {
            shell.modeRaw = modeRaw
            SegmentCleanup.run(in: modelContext)
            coordinator.setPresence(Self.presence(scenePhase))
            shell.considerLaunch(shouldShow: Tutorial.shouldShow(seen: tutorialSeen, isUITest: Self.isUITest,
                                                                 forced: Self.forceTutorial))
            // The system When In Use prompt (or the Open Settings alert), unless the tutorial is up: it runs when the
            // tutorial is dismissed. The same check runs on every foreground and on the first Drive open.
            runLocationStep()
            #if DEBUG
            UITestHarness.startIfRequested(coordinator: coordinator)
            #endif
        }
        .onChange(of: shell.hold.pickerVisible) { wasVisible, isVisible in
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
        .fullScreenCover(isPresented: tutorialShown, onDismiss: {
            // After the tutorial has gone (not while it is up): ask for location, or explain how to turn it on.
            runLocationStep()
        }) {
            TutorialView { tutorialShown.wrappedValue = false }
        }
        // The one Settings sheet, opened by the gear on every tab root (`SettingsGearButton`).
        // `$shell.showingSettings` is the single source of truth. The sheet content is given the
        // same AppShellModel instance as the gear: without `.environment(shell)`, SettingsView's
        // `@Environment(AppShellModel.self)` is missing and the app crashes on open (37c3bcd,
        // Codemagic 6b048782544e9cf6188b8502: gear tap then "Unable to monitor animations").
        .sheet(isPresented: $shell.showingSettings, onDismiss: {
            // After Settings has closed, present a requested replay from this same RootView cover
            // (a fullScreenCover nested in the Settings sheet does not reliably dismiss: test14).
            shell.settingsDidDismiss()
        }) {
            SettingsView()
                .environment(shell)
        }
        .alert(LocationAccessPolicy.settingsPromptTitle, isPresented: $showLocationAlert) {
            Button("Open Settings") { coordinator.allowLocationTapped() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(LocationAccessPolicy.permissionMessage(coordinator.authState))
        }
        .onChange(of: scenePhase) { _, newPhase in
            coordinator.setPresence(Self.presence(newPhase))
            if newPhase == .active { runLocationStep() }
        }
        .onChange(of: shell.tab) { _, newTab in
            if newTab == .drive { runLocationStep() }
        }
        .onChange(of: modeRaw) { _, new in
            if shell.modeRaw != new { shell.modeRaw = new }
            coordinator.selectedModeChanged()
        }
        #if DEBUG
        .onChange(of: shell.tab) { old, new in
            debugLog = UITestDebugProbe.appending("tab \(old.rawValue)->\(new.rawValue)", to: debugLog)
        }
        .onChange(of: modeRaw) { old, new in
            debugLog = UITestDebugProbe.appending("mode \(old)->\(new)", to: debugLog)
        }
        .overlay(alignment: .topLeading) { debugProbe }
        #endif
    }

    private var tabRoots: some View {
        ZStack {
            tabRoot(.history) { HistoryView() }
            tabRoot(.plan) { PlanView() }
            tabRoot(.drive) { DriveView() }
            tabRoot(.markers) { MarkersView() }
            tabRoot(.routes) { RoutesView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.rootTab, shell.tab)
    }

    #if DEBUG
    /// UI tests only (`-uitest-demo`): RootView's own state and the recent tab/mode changes, next to the bar's probe.
    @ViewBuilder private var debugProbe: some View {
        if UITestLaunch.isUITest {
            UITestDebugProbe.element(
                id: UITestDebugProbe.rootID,
                label: "root.tab=\(shell.tab.rawValue) root.mode=\(displayedMode.rawValue) root.hold=\(shell.hold.phase) "
                    + "chipFrames=\(shell.chipFrames.count) root.renders=\(UITestDebugProbe.countRootRender()) "
                    + "log=\(debugLog.joined(separator: ","))")
        }
    }
    #endif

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
        let tab = shell.tab
        let active = RootTabPresentation.isVisible(item, selected: tab)
        // Identifier and accessibilityHidden sit on the outermost wrapper (after the 10,000 pt offset) so a UI test
        // can query `root.history` and VoiceOver / XCUI skip the parked roots (test10 swiped a CollectionView at x=10000).
        return content()
            .opacity(active ? 1 : 0)
            .environment(\.rootTabIsActive, active)
            .offset(x: CGFloat(RootTabPresentation.xOffset(for: item, selected: tab)))
            .zIndex(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityElement(children: active ? .contain : .ignore)
            .accessibilityIdentifier(AccessibilityID.tabRoot(item))
            .accessibilityHidden(!active)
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
    /// How far the parent pads this row (a 16 pt card stack): the row bleeds back out to the screen edges.
    var bleed: CGFloat = CGFloat(ChipRowMetrics.screenMargin)
    @Environment(DriveCoordinator.self) private var coordinator
    @SceneStorage("ghostlane.userPickedRoute") private var userPickedRoute = false

    var body: some View {
        if routes.isEmpty && freeTitle == nil {
            EmptyView()
        } else {
            ChipRow(bleed: bleed) {
                if let freeTitle {
                    freeChip(freeTitle)
                }
                ForEach(routes, id: \.id) { route in
                    chip(route)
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
