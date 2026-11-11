import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            DriveView()
                .tabItem { Label("Drive", systemImage: "car.fill") }
            PlanView()
                .tabItem { Label("Leave", systemImage: "clock.arrow.circlepath") }
            HistoryView()
                .tabItem { Label("History", systemImage: "chart.xyaxis.line") }
            SightingsView()
                .tabItem { Label("Police", systemImage: "exclamationmark.shield.fill") }
            RoutesView()
                .tabItem { Label("Routes", systemImage: "map.fill") }
        }
        .onAppear {
            coordinator.setForeground(scenePhase != .background)
            // First launch: show the system When In Use prompt. requestPermissions() is a no-op after that.
            if LocationAccessPolicy.shouldRequestOnLaunch(coordinator.authState) {
                coordinator.requestPermissions()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            coordinator.setForeground(newPhase != .background)
        }
    }
}

/// Horizontal picker for the currently selected route, shared by several tabs through @AppStorage.
struct RoutePickerBar: View {
    let routes: [SavedRoute]
    @Binding var selectedID: String

    var body: some View {
        if routes.isEmpty {
            EmptyView()
        } else {
            Menu {
                ForEach(routes, id: \.id) { route in
                    Button {
                        selectedID = route.id.uuidString
                    } label: {
                        if route.id.uuidString == selectedID {
                            Label(route.name, systemImage: "checkmark")
                        } else {
                            Text(route.name)
                        }
                    }
                }
            } label: {
                HStack {
                    Image(systemName: "signpost.right.fill")
                        .foregroundStyle(Theme.accent)
                    Text(currentName)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .ghostCard()
            }
        }
    }

    private var currentName: String {
        routes.first(where: { $0.id.uuidString == selectedID })?.name ?? routes.first?.name ?? "Pick a route"
    }
}

extension Array where Element == SavedRoute {
    /// The route matching the stored id, or the first route if none matches.
    func selected(_ id: String) -> SavedRoute? {
        first(where: { $0.id.uuidString == id }) ?? first
    }
}
