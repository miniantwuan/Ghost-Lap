import SwiftUI
import SwiftData

/// Opens the saved-data store at launch (docs/phase2-group-c.md, docs/testflight-fixes-1.md).
///
/// The store folder uses `completeUntilFirstUserAuthentication` file protection (readable after the
/// first unlock since boot) and is excluded from backups, with no CloudKit. iOS can still launch
/// (pre-warm) an app after a restart before that first unlock; opening then would fail and, without
/// care, the app would sit on the temporary in-memory store with a misleading "could not open its
/// saved data" banner (R4-L4).
///
/// `UIApplication.isProtectedDataAvailable` can also read `false` during `App` init, before the
/// scene is active, even on an already-unlocked phone. The first TestFlight build waited only for
/// `protectedDataDidBecomeAvailable`, which does not fire when data is already available, so the UI
/// stuck on "Waiting for your phone to unlock..." until a lock/unlock cycle (`LaunchStorePolicy`).
///
/// Launch rules:
/// 1. Always try to open immediately. Never skip the attempt just because the flag is false.
/// 2. Never block the UI waiting on that notification alone. Also retry when the app becomes
///    active, and once more on the next main-actor turn (in case that notification was missed).
/// 3. Only stay on the waiting screen after an open attempt failed while protected data is still
///    unavailable. A later successful open uses the real store; a failure while data is available
///    falls back to the in-memory store.
///
/// Recovery path, never a crash:
/// 1. the saved store in `Application Support/GhostLane/` (until-first-unlock protection, excluded
///    from backups, no CloudKit), opened through the versioned schema and migration plan, only if
///    the folder really got both protections (R4-L2);
/// 2. if that fails (and protected data is available), a temporary in-memory store (the files on
///    disk are NOT touched, so a fixed build can still open them) plus a visible warning (routes
///    and history look empty, nothing recorded is kept) and new drives are blocked;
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
    /// Shown on the waiting screen: "Starting..." unless we know protected data is really unavailable.
    private(set) var waitMessage = LaunchStorePolicy.startingMessage
    @ObservationIgnored private var unlockObserver: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    init() {
        // GPS points used to be kept in UserDefaults. Delete that copy on EVERY launch, whichever store opens (R4-L7).
        ProtectedStorage.removeLegacyDefaults()
        // Always try immediately. The protected-data flag is untrustworthy during App init.
        attemptOpen(sceneIsActive: false)
        observeIfNeeded()
        // If didBecomeActive already fired (or the early flag read was wrong), retry on the next turn.
        Task { @MainActor [weak self] in
            self?.retryWhileWaiting(sceneIsActive: true)
        }
    }

    private func observeIfNeeded() {
        guard case .waitingForUnlock = phase else { return }
        if unlockObserver == nil {
            unlockObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.retryWhileWaiting(sceneIsActive: true) }
            }
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.retryWhileWaiting(sceneIsActive: true) }
            }
        }
    }

    private func retryWhileWaiting(sceneIsActive: Bool) {
        guard case .waitingForUnlock = phase else { return }
        attemptOpen(sceneIsActive: sceneIsActive)
        if case .waitingForUnlock = phase { return }
        clearObservers()
    }

    private func clearObservers() {
        if let unlockObserver { NotificationCenter.default.removeObserver(unlockObserver) }
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        unlockObserver = nil
        activeObserver = nil
    }

    private func attemptOpen(sceneIsActive: Bool) {
        guard case .waitingForUnlock = phase else { return }
        let available = UIApplication.shared.isProtectedDataAvailable
        waitMessage = LaunchStorePolicy.statusMessage(protectedDataAvailable: available, sceneIsActive: sceneIsActive)
        open(allowWait: true)
    }

    private func open(allowWait: Bool) {
        let schema = Schema(versionedSchema: GhostLaneCurrentSchema.self)
        #if DEBUG
        // UI tests only (`-uitest-demo`): a seeded in-memory store, never the user's files. Not temporary, so a
        // drive can start (the screenshots need a free drive running).
        if UITestLaunch.isUITest, let demo = try? UITestHarness.makeDemoContainer(schema: schema) {
            DriveCoordinator.shared.configure(container: demo, storeIsTemporary: false, storage: nil)
            phase = .ready(demo, problem: nil)
            return
        }
        #endif
        var problem = StoreRecoveryPolicy.bannerText
        if let storage = try? ProtectedStorage.standard(), let report = try? storage.prepare() {
            if report.isSecure {
                do {
                    // cloudKitDatabase: .none, so the store can never sync to iCloud.
                    let config = ModelConfiguration(schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
                    let saved = try ModelContainer(for: schema, migrationPlan: GhostLaneMigrationPlan.self, configurations: config)
                    // SQLite creates its -wal and -shm (and external-data) files lazily: protect and exclude them too.
                    if storage.reapply().failed == 0 {
                        // Defensive (R4-M4): remove the old default.store files, now that the new store opened.
                        ProtectedStorage.removeLegacyDefaultStore(in: storage.baseDirectory)
                        DriveCoordinator.shared.configure(container: saved, storeIsTemporary: false, storage: storage)
                        phase = .ready(saved, problem: nil)
                        return
                    }
                    problem = StoreRecoveryPolicy.insecureBannerText
                } catch {
                    // fall through — maybe retry if protected data is unavailable, else the temporary store
                }
            } else {
                problem = StoreRecoveryPolicy.insecureBannerText
            }
        }
        if allowWait, LaunchStorePolicy.shouldRetryRatherThanFallback(
            protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable) {
            // Do not fall back to the in-memory store yet: files may become readable after the first unlock.
            phase = .waitingForUnlock
            observeIfNeeded()
            return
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
