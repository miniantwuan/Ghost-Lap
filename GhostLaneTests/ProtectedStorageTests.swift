import SwiftData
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

/// Opens real on-disk stores written with an older schema, then reopens them the way the app does
/// (current schema plus `GhostLaneMigrationPlan`), so a migration mistake fails here and not on a phone.
final class StoreMigrationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("gl-migrate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func openCurrent(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: GhostLaneCurrentSchema.self)
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: GhostLaneMigrationPlan.self, configurations: config)
    }

    private let crumbs = [BreadcrumbPoint(lat: 40.0, lon: -75.0, t: 0, speed: nil, acc: nil),
                          BreadcrumbPoint(lat: 40.01, lon: -75.0, t: 120, speed: nil, acc: nil)]

    func testAVersion1StoreOpensWithTheCurrentSchemaAndKeepsItsRuns() throws {
        let url = root.appendingPathComponent("v1.store")
        let departure = Date(timeIntervalSince1970: 1_700_000_000)
        do {
            let schema = Schema(versionedSchema: GhostLaneSchemaV1.self)
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let context = ModelContext(old)
            let route = GhostLaneSchemaV1.SavedRoute(name: "Home to work",
                                                     start: GeoPoint(latitude: 40.0, longitude: -75.0),
                                                     end: GeoPoint(latitude: 40.01, longitude: -75.0))
            context.insert(route)
            let drive = GhostLaneSchemaV1.Drive(departure: departure, arrival: departure.addingTimeInterval(120),
                                                breadcrumbs: crumbs, distanceMeters: 1100,
                                                wasAutoStarted: true, route: route)
            context.insert(drive)
            try context.save()
        }

        let current = try openCurrent(at: url)
        let context = ModelContext(current)
        let routes = try context.fetch(FetchDescriptor<SavedRoute>())
        let drives = try context.fetch(FetchDescriptor<Drive>())
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(drives.count, 1)
        XCTAssertEqual(routes.first?.name, "Home to work")
        XCTAssertEqual(routes.first?.isTrack, false, "an old route must not become a track")
        XCTAssertEqual(drives.first?.departure, departure)
        XCTAssertEqual(drives.first?.duration ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(drives.first?.activity, .drive, "an old run must stay a drive")
        XCTAssertNil(drives.first?.countOverride)
        XCTAssertNil(drives.first?.lapData)
        XCTAssertEqual(drives.first?.route?.name, "Home to work")
    }

    func testAVersion5StoreOpensWithTheCurrentSchemaAndKeepsWalks() throws {
        let url = root.appendingPathComponent("v5.store")
        let departure = Date(timeIntervalSince1970: 1_710_000_000)
        do {
            let schema = Schema(versionedSchema: GhostLaneSchemaV5.self)
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let context = ModelContext(old)
            let route = GhostLaneSchemaV5.SavedRoute(name: "Park loop",
                                                     start: GeoPoint(latitude: 40.0, longitude: -75.0),
                                                     end: GeoPoint(latitude: 40.01, longitude: -75.0))
            context.insert(route)
            let walk = GhostLaneSchemaV5.Drive(departure: departure, arrival: departure.addingTimeInterval(600),
                                               breadcrumbs: crumbs, distanceMeters: 1100,
                                               wasAutoStarted: false, route: route,
                                               activityRaw: ActivityMode.walk.rawValue)
            context.insert(walk)
            try context.save()
        }

        let current = try openCurrent(at: url)
        let context = ModelContext(current)
        let drives = try context.fetch(FetchDescriptor<Drive>())
        XCTAssertEqual(drives.count, 1)
        XCTAssertEqual(drives.first?.activity, .walk)
        XCTAssertNil(drives.first?.lapData)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedRoute>()).first?.isTrack, false)
    }

    func testTheMigrationPlanListsEveryVersionInOrderAndEndsAtTheCurrentSchema() {
        let majors = GhostLaneMigrationPlan.schemas.map { $0.versionIdentifier.major }
        XCTAssertEqual(majors, Array(1...majors.count))
        XCTAssertEqual(majors.last, GhostLaneCurrentSchema.versionIdentifier.major)
        XCTAssertEqual(GhostLaneMigrationPlan.stages.count, GhostLaneMigrationPlan.schemas.count - 1)
    }
}
