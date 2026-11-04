import SwiftUI
import SwiftData

@main
@MainActor
struct GhostLaneApp: App {
    /// nil only if even a temporary in-memory store could not be made; the app then shows an error screen instead of crashing.
    private let container: ModelContainer?
    /// Set when the saved data could not be opened and this session runs on a temporary store (or cannot run).
    private let storeProblem: String?
    @State private var coordinator: DriveCoordinator

    init() {
        let opened = Self.openStore()
        self.container = opened.container
        self.storeProblem = opened.problem

        // Create the coordinator right away so location and geofence events are handled as soon as
        // the app is open. Ghost Lane has no background tracking.
        let coordinator = DriveCoordinator.shared
        if let container = opened.container {
            coordinator.configure(container: container)
        }
        _coordinator = State(initialValue: coordinator)
    }

    /// Recovery path, never a crash:
    /// 1. the saved store, through the versioned schema and migration plan;
    /// 2. if that fails, a temporary in-memory store (the files on disk are NOT touched, so a fixed build can still open them)
    ///    plus a visible warning that this session's data will not be kept;
    /// 3. if even that fails, an error screen.
    private static func openStore() -> (container: ModelContainer?, problem: String?) {
        let schema = Schema(GhostLaneSchemaV1.models, version: GhostLaneSchemaV1.versionIdentifier)
        do {
            let saved = try ModelContainer(for: schema, migrationPlan: GhostLaneMigrationPlan.self)
            return (saved, nil)
        } catch {
            let reason = "Ghost Lane could not open its saved data, so this session is temporary: drives and reports you record now will be lost when the app closes. Your saved data was left untouched. Updating the app may fix this."
            do {
                let memory = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                return (memory, reason)
            } catch {
                return (nil, reason)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                RootView()
                    .environment(coordinator)
                    .preferredColorScheme(.dark)
                    .tint(Theme.accent)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let storeProblem {
                            Text(storeProblem)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.warning)
                        }
                    }
                    .modelContainer(container)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                    Text("Ghost Lane could not start")
                        .font(.title3.weight(.bold))
                    Text(storeProblem ?? "Its data could not be opened.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .preferredColorScheme(.dark)
            }
        }
    }
}
