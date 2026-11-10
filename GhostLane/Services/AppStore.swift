import SwiftUI
import SwiftData

/// Opens the saved-data store at launch (docs/phase2-group-c.md).
///
/// The store folder has complete file protection, so it cannot be opened while the phone is locked. iOS can launch (pre-warm)
/// an app while the phone is still locked after a restart; opening then would fail and, without this, the app would sit on
/// the temporary in-memory store with a misleading "could not open its saved data" banner (R4-L4). So the store is opened
/// as soon as protected data is available, and the screen says it is waiting until then.
///
/// Recovery path, never a crash:
/// 1. the saved store in `Application Support/GhostLane/` (complete file protection, excluded from backups, no CloudKit),
///    opened through the versioned schema and migration plan, only if the folder really got both protections (R4-L2);
/// 2. if that fails, a temporary in-memory store (the files on disk are NOT touched, so a fixed build can still open them)
///    plus a visible warning (routes and history look empty, nothing recorded is kept) and new drives are blocked;
/// 3. if even that fails, an error screen.
@MainActor
@Observable
final class AppStore {
    enum Phase {
        case waitingForUnlock
        /// `problem` is set when this session runs on the temporary store.
        case ready(ModelContainer, problem: String?)
        case failed(String)
    }

    private(set) var phase: Phase = .waitingForUnlock
    @ObservationIgnored private var unlockObserver: NSObjectProtocol?

    init() {
        // GPS points used to be kept in UserDefaults. Delete that copy on EVERY launch, whichever store opens (R4-L7).
        ProtectedStorage.removeLegacyDefaults()
        if UIApplication.shared.isProtectedDataAvailable {
            open()
        } else {
            unlockObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.openAfterUnlock() }
            }
        }
    }

    private func openAfterUnlock() {
        guard case .waitingForUnlock = phase else { return }
        if let unlockObserver { NotificationCenter.default.removeObserver(unlockObserver) }
        unlockObserver = nil
        open()
    }

    private func open() {
        let schema = Schema(versionedSchema: GhostLaneCurrentSchema.self)
        var problem = StoreRecoveryPolicy.bannerText
        if let storage = try? ProtectedStorage.standard(), let report = try? storage.prepare() {
            if report.isSecure {
                do {
                    // cloudKitDatabase: .none, so the store can never sync to iCloud.
                    let config = ModelConfiguration(schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
                    let saved = try ModelContainer(for: schema, migrationPlan: GhostLaneMigrationPlan.self, configurations: config)
                    // SQLite creates its -wal and -shm (and external-data) files lazily: protect and exclude them too.
                    if storage.reapply().failed == 0 {
                        // Defensive (R4-M4): remove the old default.store files, now that the new store opened. No build was ever installed on a device (Anthony confirmed, 2026-11-10), so nothing to migrate.
                        ProtectedStorage.removeLegacyDefaultStore(in: storage.baseDirectory)
                        DriveCoordinator.shared.configure(container: saved, storeIsTemporary: false, storage: storage)
                        phase = .ready(saved, problem: nil)
                        return
                    }
                    problem = StoreRecoveryPolicy.insecureBannerText
                } catch {
                    // fall through to the temporary store
                }
            } else {
                problem = StoreRecoveryPolicy.insecureBannerText
            }
        }
        do {
            let memory = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            DriveCoordinator.shared.configure(container: memory, storeIsTemporary: true, storage: nil)
            phase = .ready(memory, problem: problem)
        } catch {
            phase = .failed(problem)
        }
    }
}
