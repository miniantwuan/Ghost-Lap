import Foundation

/// Where Ghost Lane keeps its files, and how they are protected (docs/privacy-review.md findings 2 and 3).
///
/// Everything lives in ONE directory, `Application Support/GhostLane/`:
/// - the SwiftData store (`GhostLane.store` plus SQLite's `-wal` and `-shm` files)
/// - the snapshot of the drive in progress (`ActiveDrive.json`)
///
/// The directory is created with `completeUntilFirstUserAuthentication` file protection (readable after the first unlock
/// since boot, including while the phone is later locked) and marked excluded from iCloud and device backups. Both
/// settings are applied to the directory and re-applied to the files in it. Complete protection (`NSFileProtectionComplete`)
/// was dropped because `isProtectedDataAvailable` can read false during App init on an unlocked phone, and Complete
/// files can then fail to open (see `LaunchStorePolicy` and docs/testflight-fixes-1.md). Pure Foundation so the file
/// handling can be unit tested; the iOS-only protection calls are compiled only on iOS.
struct ProtectedStorage {
    static let directoryName = "GhostLane"
    static let storeFileName = "GhostLane.store"
    static let activeDriveFileName = "ActiveDrive.json"
    /// The UserDefaults key old builds used for the drive snapshot (it held GPS points). It is deleted at launch.
    static let legacyActiveDriveDefaultsKey = "ghostlane.activeDrive"

    let directory: URL

    var storeURL: URL { directory.appendingPathComponent(Self.storeFileName) }
    var activeDriveURL: URL { directory.appendingPathComponent(Self.activeDriveFileName) }

    init(directory: URL) { self.directory = directory }

    /// `Application Support/GhostLane/` of this app.
    static func standard(fileManager: FileManager = .default) throws -> ProtectedStorage {
        let base = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                       appropriateFor: nil, create: true)
        return ProtectedStorage(directory: base.appendingPathComponent(directoryName, isDirectory: true))
    }

    /// What `prepare()` managed to set. Anything false means the data is less protected than intended.
    struct Report: Equatable {
        var directoryExists = false
        var excludedFromBackup = false
        /// Always false off iOS (the simulator and Linux ignore file protection).
        var fileProtectionApplied = false
        /// How many items inside the directory (any depth) a failed protection or exclusion call touched.
        var failedItems = 0

        /// True when the folder may be used. On a real iPhone BOTH file protection (until first unlock) and the backup
        /// exclusion must have worked (and none of the files inside failed); otherwise the app falls back to the in-memory
        /// store and says so (R4-L2). The simulator and Linux have no file protection, and Linux no backup flag, so they
        /// only need the folder.
        var isSecure: Bool {
            guard directoryExists, failedItems == 0 else { return false }
            #if os(iOS)
            #if targetEnvironment(simulator)
            return excludedFromBackup
            #else
            return fileProtectionApplied && excludedFromBackup
            #endif
            #elseif canImport(Darwin)
            return excludedFromBackup
            #else
            return true
            #endif
        }
    }

    /// Creates the directory, applies until-first-unlock protection and the backup exclusion, and re-applies both to
    /// the files already inside (the SQLite files get the directory's class when created, this makes sure of it).
    @discardableResult
    func prepare(fileManager: FileManager = .default) throws -> Report {
        var report = Report()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        report.directoryExists = true
        report.fileProtectionApplied = Self.applyProtection(to: directory, fileManager: fileManager)
        report.excludedFromBackup = Self.excludeFromBackup(directory)
        report.failedItems = reapply(fileManager: fileManager).failed
        return report
    }

    /// Applies protection and the backup exclusion to everything inside the directory, at ANY depth. SwiftData keeps
    /// large values in `.GhostLane_SUPPORT/_EXTERNAL_DATA/` next to the store, so a flat listing is not enough (R4-L2).
    /// Call after the store has been opened (SQLite creates its files lazily) and again after saves (throttled by the caller).
    /// A file that disappears between the listing and the attribute call (SQLite removing `-wal`/`-shm`) is skipped,
    /// not counted as a failure; a real failure is retried once (R5-L3).
    /// - Returns: items visited and items where a call failed (a failure is reported, not hidden).
    @discardableResult
    func reapply(fileManager: FileManager = .default) -> (visited: Int, failed: Int) {
        var visited = 0, failed = 0
        let items = fileManager.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for url in items {
            guard fileManager.fileExists(atPath: url.path) else { continue }
            visited += 1
            if protectItem(url, fileManager: fileManager) { continue }
            // Retry once. If SQLite removed the file after the first attempt, do not count a failure (R5-L3).
            let stillThere = fileManager.fileExists(atPath: url.path)
            let retryOK = stillThere && protectItem(url, fileManager: fileManager)
            if Self.countsAsReapplyFailure(fileExists: stillThere, firstAttemptSucceeded: false, retrySucceeded: retryOK) {
                failed += 1
            }
        }
        return (visited, failed)
    }

    /// A listed file that no longer exists is not a failure: SQLite can drop `-wal`/`-shm` between
    /// the directory listing and the attribute call (R5-L3).
    static func countsAsReapplyFailure(fileExists: Bool, firstAttemptSucceeded: Bool, retrySucceeded: Bool) -> Bool {
        guard fileExists else { return false }
        return !firstAttemptSucceeded && !retrySucceeded
    }

    private func protectItem(_ url: URL, fileManager: FileManager) -> Bool {
        var ok = true
        #if os(iOS)
        ok = Self.applyProtection(to: url, fileManager: fileManager) && ok
        #endif
        #if canImport(Darwin)
        ok = Self.excludeFromBackup(url) && ok
        #endif
        return ok
    }

    func isExcludedFromBackup(_ url: URL? = nil) -> Bool {
        let target = url ?? directory
        return (try? target.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup ?? false
    }

    // MARK: Active drive snapshot (replaces UserDefaults)

    /// Writes the snapshot atomically, protected until first unlock (iOS) and backup-excluded.
    func writeActiveDrive(_ data: Data, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try data.write(to: activeDriveURL, options: options)
        _ = Self.excludeFromBackup(activeDriveURL)
    }

    func readActiveDrive() -> Data? {
        try? Data(contentsOf: activeDriveURL)
    }

    func deleteActiveDrive(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: activeDriveURL)
    }

    /// Removes the old GPS-bearing UserDefaults entry. Safe to call on every launch.
    static func removeLegacyDefaults(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: legacyActiveDriveDefaultsKey)
    }

    // MARK: Old default store (defensive cleanup, R4-M4)

    /// Names of the files and folder SwiftData's DEFAULT configuration creates in Application Support.
    /// An early build (never installed on a phone) opened the store there before it moved into `GhostLane/`.
    static let legacyDefaultStoreNames = ["default.store", "default.store-wal", "default.store-shm", ".default_SUPPORT"]

    /// Deletes the old default store files in `base` (Application Support). Call ONLY after the new store opened fine,
    /// so a failure never costs data that could still be read. Defensive: no released build ever wrote there.
    /// - Returns: the names that were removed.
    @discardableResult
    static func removeLegacyDefaultStore(in base: URL, fileManager: FileManager = .default) -> [String] {
        var removed: [String] = []
        for name in legacyDefaultStoreNames {
            let url = base.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            if (try? fileManager.removeItem(at: url)) != nil { removed.append(name) }
        }
        return removed
    }

    /// The folder that holds `GhostLane/` (Application Support).
    var baseDirectory: URL { directory.deletingLastPathComponent() }

    // MARK: Platform pieces

    @discardableResult
    private static func applyProtection(to url: URL, fileManager: FileManager) -> Bool {
        #if os(iOS)
        do {
            try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    @discardableResult
    private static func excludeFromBackup(_ url: URL) -> Bool {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try target.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }
}

/// Privacy rules for the place search (finding 1): the search text goes to Apple Maps, together with a REGION. The region's
/// centre is rounded to a coarse grid so the exact position is not sent.
enum SearchPrivacy {
    /// Grid step in degrees (0.25 degrees is about 28 km of latitude).
    static let gridDegrees: Double = 0.25
    static let regionMeters: Double = 200_000
    static let note = "Search sends what you type and a rough area (about 25 km, not your exact position) to Apple Maps. The map itself loads its tiles from Apple, which sees the area you are viewing."
    /// One-line version for the place-picker sheet (the full note sits behind an info button).
    static let shortNote = "Search sends what you type and a rough area, not your exact position, to Apple Maps."

    /// Rounds a coordinate to the nearest grid line. Never returns the original point unless it is on the grid.
    static func coarsened(_ point: GeoPoint, step: Double = gridDegrees) -> GeoPoint {
        func snap(_ v: Double) -> Double { (v / step).rounded() * step }
        return GeoPoint(latitude: min(90, max(-90, snap(point.latitude))),
                        longitude: min(180, max(-180, snap(point.longitude))))
    }
}
