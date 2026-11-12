import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    /// Landing tab stays Drive, even though Drive is now the center (third) tab.
    @State private var tab: RootTab = .drive

    var body: some View {
        TabView(selection: $tab) {
            HistoryView()
                .tabItem { Label("History", systemImage: "chart.xyaxis.line") }
                .tag(RootTab.history)
            PlanView()
                .tabItem { Label("Plan", systemImage: "clock.arrow.circlepath") }
                .tag(RootTab.plan)
            DriveView()
                .tabItem { driveTabLabel }
                .tag(RootTab.drive)
            SightingsView()
                .tabItem { Label("Reports", systemImage: "exclamationmark.shield.fill") }
                .tag(RootTab.reports)
            RoutesView()
                .tabItem { Label("Routes", systemImage: "map.fill") }
                .tag(RootTab.routes)
        }
        .onAppear {
            SegmentCleanup.run(in: modelContext)
            coordinator.setPresence(Self.presence(scenePhase))
            // First launch: show the system When In Use prompt. requestPermissions() is a no-op after that.
            if LocationAccessPolicy.shouldRequestOnLaunch(coordinator.authState) {
                coordinator.requestPermissions()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            coordinator.setPresence(Self.presence(newPhase))
        }
    }

    /// Filled, larger car symbol so Drive reads as the primary, center tab. Standard TabView, not a custom bar.
    private var driveTabLabel: some View {
        Label {
            Text("Drive")
        } icon: {
            Image(systemName: "car.fill")
                .imageScale(.large)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .symbolRenderingMode(.hierarchical)
        }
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

/// Tab tags for `TabView(selection:)`. Internal names stay independent of the user-facing labels (Plan, Reports).
private enum RootTab: Hashable {
    case history, plan, drive, reports, routes
}

/// Horizontal chips for the currently selected route, shared by Drive, Plan and History.
///
/// On first appearance (and again when the first GPS fix arrives) the chip whose start is nearest
/// the current location is selected (`RouteAutoSelect`). A tap sets `userPickedRoute` for the rest
/// of this scene session so later fixes do not steal the choice.
struct RoutePickerBar: View {
    let routes: [SavedRoute]
    @Binding var selectedID: String
    @Environment(DriveCoordinator.self) private var coordinator
    @SceneStorage("ghostlane.userPickedRoute") private var userPickedRoute = false

    var body: some View {
        if routes.isEmpty {
            EmptyView()
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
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

    private func chip(_ route: SavedRoute) -> some View {
        let isSelected = route.id == routes.selected(selectedID)?.id
        return Button {
            selectedID = route.id.uuidString
            userPickedRoute = true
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
