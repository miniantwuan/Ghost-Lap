import XCTest
@testable import GhostLane

/// Group (c): privacy Mediums (docs/privacy-review.md findings 1 to 3).
final class ProtectedStorageTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("gl-storage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func storage() -> ProtectedStorage {
        ProtectedStorage(directory: root.appendingPathComponent(ProtectedStorage.directoryName, isDirectory: true))
    }

    func testPrepareCreatesTheFolderAndExcludesItFromBackup() throws {
        let s = storage()
        let report = try s.prepare()
        XCTAssertTrue(report.directoryExists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.directory.path))
        #if os(iOS) && !targetEnvironment(simulator)
        XCTAssertTrue(report.fileProtectionApplied)
        #endif
        #if canImport(Darwin)
        XCTAssertTrue(report.excludedFromBackup)
        XCTAssertTrue(s.isExcludedFromBackup())
        #endif
        XCTAssertEqual(s.storeURL.lastPathComponent, "GhostLane.store")
        XCTAssertEqual(s.storeURL.deletingLastPathComponent().path, s.directory.path)   // the store lives inside the protected folder
        XCTAssertEqual(s.activeDriveURL.deletingLastPathComponent().path, s.directory.path)
    }

    func testPrepareIsRepeatableAndCoversFilesCreatedLater() throws {
        let s = storage()
        try s.prepare()
        // SQLite creates its files after the store opens.
        for name in ["GhostLane.store", "GhostLane.store-wal", "GhostLane.store-shm"] {
            FileManager.default.createFile(atPath: s.directory.appendingPathComponent(name).path, contents: Data([1]))
        }
        s.reapply()
        try s.prepare()
        #if canImport(Darwin)
        for name in ["GhostLane.store", "GhostLane.store-wal", "GhostLane.store-shm"] {
            XCTAssertTrue(s.isExcludedFromBackup(s.directory.appendingPathComponent(name)), name)
        }
        #endif
    }

    func testActiveDriveSnapshotRoundTripsThroughAFileNotUserDefaults() throws {
        let s = storage()
        try s.prepare()
        XCTAssertNil(s.readActiveDrive())
        let state = ActiveDriveState(routeID: UUID(), routeName: "A to B", startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                     autoStarted: false,
                                     points: [BreadcrumbPoint(lat: 40, lon: -74, t: 0, speed: 3)], distanceMeters: 5)
        let data = try JSONEncoder().encode(state)
        try s.writeActiveDrive(data)
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.activeDriveURL.path))
        let back = try JSONDecoder().decode(ActiveDriveState.self, from: XCTUnwrap(s.readActiveDrive()))
        XCTAssertEqual(back, state)
        // Overwrite works (atomic replace).
        try s.writeActiveDrive(Data("{}".utf8))
        XCTAssertEqual(s.readActiveDrive(), Data("{}".utf8))
        s.deleteActiveDrive()
        XCTAssertNil(s.readActiveDrive())
        s.deleteActiveDrive()   // deleting twice is fine
    }

    func testWriteWorksEvenIfTheFolderIsMissing() throws {
        let s = storage()
        try s.writeActiveDrive(Data("x".utf8))
        XCTAssertEqual(s.readActiveDrive(), Data("x".utf8))
    }

    func testLegacyUserDefaultsKeyIsRemoved() {
        let suite = "gl-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("old gps points".utf8), forKey: ProtectedStorage.legacyActiveDriveDefaultsKey)
        defaults.set("keep", forKey: "selectedRouteID")
        ProtectedStorage.removeLegacyDefaults(defaults)
        XCTAssertNil(defaults.data(forKey: ProtectedStorage.legacyActiveDriveDefaultsKey))
        XCTAssertEqual(defaults.string(forKey: "selectedRouteID"), "keep")      // other settings untouched
        ProtectedStorage.removeLegacyDefaults(defaults)                          // safe to repeat
        XCTAssertEqual(ProtectedStorage.legacyActiveDriveDefaultsKey, "ghostlane.activeDrive")
    }

    // MARK: Place search privacy (finding 1)

    func testSearchCentreIsRoundedToACoarseGrid() {
        let exact = GeoPoint(latitude: 41.49932, longitude: -81.69412)
        let rough = SearchPrivacy.coarsened(exact)
        XCTAssertEqual(rough.latitude, 41.5, accuracy: 1e-9)
        XCTAssertEqual(rough.longitude, -81.75, accuracy: 1e-9)
        XCTAssertGreaterThan(exact.distance(to: rough), 100)                  // not the exact position
        XCTAssertLessThan(exact.distance(to: rough), 20_000)                  // but still the right area (200 km region)
        // Everything in one grid cell maps to the same point, so nearby positions are indistinguishable.
        XCTAssertEqual(SearchPrivacy.coarsened(GeoPoint(latitude: 41.51, longitude: -81.70)),
                       SearchPrivacy.coarsened(GeoPoint(latitude: 41.60, longitude: -81.80)))
        // Clamped at the poles / dateline.
        XCTAssertEqual(SearchPrivacy.coarsened(GeoPoint(latitude: 89.99, longitude: 179.99)).latitude, 90)
        XCTAssertEqual(SearchPrivacy.coarsened(GeoPoint(latitude: 89.99, longitude: 179.99)).longitude, 180)
        XCTAssertTrue(SearchPrivacy.note.contains("not your exact position"))
    }
}
