import SwiftUI
import SwiftData

@main
@MainActor
struct GhostLaneApp: App {
    private let container: ModelContainer
    @State private var coordinator: DriveCoordinator

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: SavedRoute.self, Drive.self, PoliceSighting.self)
        } catch {
            fatalError("Could not create the SwiftData container: \(error)")
        }
        self.container = container

        // Create the coordinator right away so geofence events that relaunch the app
        // in the background are delivered to it.
        let coordinator = DriveCoordinator.shared
        coordinator.configure(container: container)
        _coordinator = State(initialValue: coordinator)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(coordinator)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .modelContainer(container)
    }
}
