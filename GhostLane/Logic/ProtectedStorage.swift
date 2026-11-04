import Foundation

/// Where Ghost Lane keeps its files, and how they are protected (docs/privacy-review.md findings 2 and 3).
///
/// Everything lives in ONE directory, `Application Support/GhostLane/`:
/// - the SwiftData store (`GhostLane.store` plus SQLite's `-wal` and `-shm` files)
/// - the snapshot of the drive in progress (`ActiveDrive.json`)
///
/// The directory is created with complete file protection (`NSFileProtectionComplete`: unreadable while the phone is locked)
/// and marked excluded from iCloud and device backups. Both settings are applied to the directory and re-applied to the files
/// in it. Pure Foundation so the file handling can be unit tested; the iOS-only protection calls are compiled only on iOS.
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
        var completeProtection = false
    }

    /// Creates the directory, applies complete protection and the backup exclusion, and re-applies both to the files
    /// already inside (the SQLite files get the directory's class when created, this makes sure of it).
    @discardableResult
    func prepare(fileManager: FileManager = .default) throws -> Report {
        var report = Report()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        report.directoryExists = true
        report.completeProtection = Self.applyProtection(to: directory, fileManager: fileManager)
        report.excludedFromBackup = Self.excludeFromBackup(directory)
        for url in (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            _ = Self.applyProtection(to: url, fileManager: fileManager)
            _ = Self.excludeFromBackup(url)
        }
        return report
    }

    /// Call after the store has been opened: SQLite creates its files lazily.
    func reapply(fileManager: FileManager = .default) {
        for url in (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            _ = Self.applyProtection(to: url, fileManager: fileManager)
            _ = Self.excludeFromBackup(url)
        }
    }

    func isExcludedFromBackup(_ url: URL? = nil) -> Bool {
        let target = url ?? directory
        return (try? target.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup ?? false
    }

    // MARK: Active drive snapshot (replaces UserDefaults)

    /// Writes the snapshot atomically, complete-protected (iOS) and backup-excluded.
    func writeActiveDrive(_ data: Data, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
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

    // MARK: Platform pieces

    @discardableResult
    private static func applyProtection(to url: URL, fileManager: FileManager) -> Bool {
        #if os(iOS)
        do {
            try fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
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
    static let note = "Search sends what you type and a rough area (about 25 km, not your exact position) to Apple Maps."

    /// Rounds a coordinate to the nearest grid line. Never returns the original point unless it is on the grid.
    static func coarsened(_ point: GeoPoint, step: Double = gridDegrees) -> GeoPoint {
        func snap(_ v: Double) -> Double { (v / step).rounded() * step }
        return GeoPoint(latitude: min(90, max(-90, snap(point.latitude))),
                        longitude: min(180, max(-180, snap(point.longitude))))
    }
}
