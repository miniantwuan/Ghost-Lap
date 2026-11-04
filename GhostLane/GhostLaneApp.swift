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
            coordinator.configure(container: container, storeIsTemporary: opened.problem != nil, storage: opened.storage)
        }
        _coordinator = State(initialValue: coordinator)
    }

    /// Recovery path, never a crash:
    /// 1. the saved store in `Application Support/GhostLane/` (complete file protection, excluded from backups, no CloudKit),
    ///    opened through the versioned schema and migration plan;
    /// 2. if that fails, a temporary in-memory store (the files on disk are NOT touched, so a fixed build can still open them)
    ///    plus a visible warning (routes and history look empty, nothing recorded is kept) and new drives are blocked;
    /// 3. if even that fails, an error screen.
    /// If the protected folder cannot be prepared, the app does NOT fall back to an unprotected location: it takes path 2.
    private static func openStore() -> (container: ModelContainer?, problem: String?, storage: ProtectedStorage?) {
        let schema = Schema(GhostLaneSchemaV1.models, version: GhostLaneSchemaV1.versionIdentifier)
        if let storage = try? ProtectedStorage.standard(), (try? storage.prepare()) != nil {
            do {
                // cloudKitDatabase: .none, so the store can never sync to iCloud.
                let config = ModelConfiguration(schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
                let saved = try ModelContainer(for: schema, migrationPlan: GhostLaneMigrationPlan.self, configurations: config)
                storage.reapply()   // SQLite creates its -wal and -shm files lazily
                return (saved, nil, storage)
            } catch {
                // fall through to the temporary store
            }
        }
        let reason = StoreRecoveryPolicy.bannerText
        do {
            let memory = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            return (memory, reason, nil)
        } catch {
            return (nil, reason, nil)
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
