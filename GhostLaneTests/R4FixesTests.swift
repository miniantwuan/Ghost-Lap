import XCTest
@testable import GhostLane

/// Round 4 (docs/recheck-group-c.md): M1 finish across a lock, M2 discard lock, M4 old store, L1, L2, L5, L8.
final class R4FixesTests: XCTestCase {
    private let policy = DrivePolicy()
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("gl-r4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: M1 pauses after the arrival do not touch the drive

    func testPauseThatStartsAfterArrivalIsIgnored() {
        let afterArrival = DrivePause(start: 900, end: 1500)
        XCTAssertFalse(policy.isGhostEligible(pauses: [afterArrival]))                                   // old rule: ineligible
        XCTAssertTrue(policy.isGhostEligible(pauses: [afterArrival], arrivalOffset: 840))               // new rule: arrived at 840 s
        XCTAssertEqual(DrivePolicy.pausesBefore(arrivalOffset: 840, [afterArrival]), [])
    }

    func testPauseThatStartedBeforeArrivalStillCounts() {
        let before = DrivePause(start: 300, end: 330)
        let spanning = DrivePause(start: 800, end: 1500)        // began before the arrival, ran past it
        XCTAssertFalse(policy.isGhostEligible(pauses: [before], arrivalOffset: 840))
        XCTAssertFalse(policy.isGhostEligible(pauses: [spanning], arrivalOffset: 840))
        XCTAssertEqual(DrivePolicy.pausesBefore(arrivalOffset: 840, [before, spanning, DrivePause(start: 840, end: 900)]),
                       [before, spanning])                       // a pause starting exactly at the arrival is after it
        XCTAssertTrue(policy.isGhostEligible(pauses: [], arrivalOffset: 840))
    }

    func testAwayAfterArrivalWouldHaveCancelledButThePendingFinishComesFirst() {
        // The old order (applyReturn first) ended a run away over 5 minutes; a pending finish is judged on the arrival instead.
        XCTAssertEqual(policy.pauseVerdict(away: 600), .end)
        let arrival = Date(timeIntervalSince1970: 1_800_000_840)
        let pending = PendingFinish(arrival: arrival)
        XCTAssertTrue(PendingFinish.shouldRun(pending: pending, protectedDataAvailable: true, driveActive: true))
    }

    func testPendingFinishRunsOnlyWhenUnlockedAndADriveIsOpen() {
        let p = PendingFinish(arrival: Date())
        XCTAssertFalse(PendingFinish.shouldRun(pending: p, protectedDataAvailable: false, driveActive: true))   // still locked
        XCTAssertFalse(PendingFinish.shouldRun(pending: nil, protectedDataAvailable: true, driveActive: true))
        XCTAssertFalse(PendingFinish.shouldRun(pending: p, protectedDataAvailable: true, driveActive: false))   // drive already gone
        XCTAssertTrue(PendingFinish.shouldRun(pending: p, protectedDataAvailable: true, driveActive: true))
    }

    func testSecondFinishRequestKeepsTheEarlierArrivalAndSaveAnyway() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let first = PendingFinish(arrival: t0, forceSave: false, reason: "arrived")
        let later = PendingFinish(arrival: t0.addingTimeInterval(120), forceSave: true, reason: nil)
        let merged = PendingFinish.merged(existing: first, new: later)
        XCTAssertEqual(merged.arrival, t0)
        XCTAssertTrue(merged.forceSave)
        XCTAssertEqual(merged.reason, "arrived")
        XCTAssertEqual(PendingFinish.merged(existing: nil, new: later), later)
    }

    func testPointsAfterTheArrivalAreDropped() {
        let pts = [BreadcrumbPoint(lat: 40, lon: -74, t: 0), BreadcrumbPoint(lat: 40.01, lon: -74, t: 840),
                   BreadcrumbPoint(lat: 40.02, lon: -74, t: 900)]
        XCTAssertEqual(PendingFinish.points(pts, upTo: 840).map { $0.t }, [0, 840])
    }

    // MARK: M2 the discard rule the coordinator enforces

    func testDiscardIsRefusedAtTwoMetersPerSecondWithAFreshFix() {
        XCTAssertFalse(DriveSafety.canDiscard(speed: 2.0, fixAge: 3))
        XCTAssertFalse(DriveSafety.canDiscard(speed: 15, fixAge: 10))
        XCTAssertTrue(DriveSafety.canDiscard(speed: 1.9, fixAge: 3))
        XCTAssertTrue(DriveSafety.canDiscard(speed: 15, fixAge: 11))     // stale fix: not "moving"
        XCTAssertTrue(DriveSafety.canDiscard(speed: nil, fixAge: nil))
        XCTAssertTrue(DriveSafety.pullOverToDiscardMessage(for: .drive).hasPrefix("Pull over"))
    }

    // MARK: M4 old default store

    func testOldDefaultStoreFilesAreRemovedOnlyWhenPresentAndNothingElseIsTouched() throws {
        let fm = FileManager.default
        XCTAssertEqual(ProtectedStorage.removeLegacyDefaultStore(in: root), [])             // nothing there: fine
        for n in ["default.store", "default.store-wal", "default.store-shm"] {
            fm.createFile(atPath: root.appendingPathComponent(n).path, contents: Data([1]))
        }
        let support = root.appendingPathComponent(".default_SUPPORT/_EXTERNAL_DATA", isDirectory: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        fm.createFile(atPath: support.appendingPathComponent("blob").path, contents: Data([2]))
        // The new store folder and an unrelated file must survive.
        let s = ProtectedStorage(directory: root.appendingPathComponent("GhostLane", isDirectory: true))
        try s.prepare()
        fm.createFile(atPath: s.storeURL.path, contents: Data([3]))
        fm.createFile(atPath: root.appendingPathComponent("other.txt").path, contents: Data([4]))

        let removed = ProtectedStorage.removeLegacyDefaultStore(in: s.baseDirectory)
        XCTAssertEqual(Set(removed), Set(ProtectedStorage.legacyDefaultStoreNames))
        for n in ProtectedStorage.legacyDefaultStoreNames {
            XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent(n).path), n)
        }
        XCTAssertTrue(fm.fileExists(atPath: s.storeURL.path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("other.txt").path))
        XCTAssertEqual(ProtectedStorage.removeLegacyDefaultStore(in: s.baseDirectory), [])  // second launch: nothing to do
    }

    // MARK: L1 quiet "Already logged"

    func testDuplicateTapShowsAQuietNoticeOnlyWhenNoSnackbarIsUp() {
        let up = ReportNotice(kind: .logged, message: ReportNotice.loggedMessage)
        XCTAssertNil(ReportNotice.duplicateNotice(current: up))                 // Undo snackbar stays untouched
        let quiet = ReportNotice.duplicateNotice(current: nil)
        XCTAssertEqual(quiet?.kind, .info)
        XCTAssertEqual(quiet?.message, "Already logged")
        XCTAssertEqual(quiet?.isQuiet, true)
        XCTAssertEqual(quiet?.canUndo, false)
        XCTAssertNotNil(quiet?.visibleSeconds)
        XCTAssertFalse(up.isQuiet)
    }

    // MARK: L2 recursive protection and the secure check

    func testVanishedFilesAreNotCountedAsReapplyFailures() {
        XCTAssertFalse(ProtectedStorage.countsAsReapplyFailure(fileExists: false, firstAttemptSucceeded: false, retrySucceeded: false))
        XCTAssertFalse(ProtectedStorage.countsAsReapplyFailure(fileExists: true, firstAttemptSucceeded: true, retrySucceeded: false))
        XCTAssertFalse(ProtectedStorage.countsAsReapplyFailure(fileExists: true, firstAttemptSucceeded: false, retrySucceeded: true))
        XCTAssertTrue(ProtectedStorage.countsAsReapplyFailure(fileExists: true, firstAttemptSucceeded: false, retrySucceeded: false))
    }

    func testReapplyWalksNestedFolders() throws {
        let s = ProtectedStorage(directory: root.appendingPathComponent("GhostLane", isDirectory: true))
        try s.prepare()
        let nested = s.directory.appendingPathComponent(".GhostLane_SUPPORT/_EXTERNAL_DATA", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let blob = nested.appendingPathComponent("blob")
        FileManager.default.createFile(atPath: blob.path, contents: Data([1]))
        let result = s.reapply()
        XCTAssertEqual(result.visited, 3)       // .GhostLane_SUPPORT, _EXTERNAL_DATA, blob
        XCTAssertEqual(result.failed, 0)
        #if canImport(Darwin)
        XCTAssertTrue(s.isExcludedFromBackup(blob))
        XCTAssertTrue(s.isExcludedFromBackup(nested))
        #endif
    }

    func testPrepareReportIsSecureHere() throws {
        let s = ProtectedStorage(directory: root.appendingPathComponent("GhostLane", isDirectory: true))
        XCTAssertTrue(try s.prepare().isSecure)
    }

    func testReportIsInsecureWhenAnyProtectionStepFailed() {
        var r = ProtectedStorage.Report(directoryExists: true, excludedFromBackup: true, fileProtectionApplied: true, failedItems: 0)
        #if os(iOS) && !targetEnvironment(simulator)
        XCTAssertTrue(r.isSecure)
        r.fileProtectionApplied = false
        XCTAssertFalse(r.isSecure)
        r.fileProtectionApplied = true
        #endif
        r.failedItems = 1
        XCTAssertFalse(r.isSecure)
        XCTAssertFalse(ProtectedStorage.Report().isSecure)                      // nothing prepared
        XCTAssertTrue(StoreRecoveryPolicy.insecureBannerText.contains("could not protect"))
    }

    func testThrottle() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(Throttle.isDue(last: nil, now: t0, interval: 60))
        XCTAssertFalse(Throttle.isDue(last: t0, now: t0.addingTimeInterval(59), interval: 60))
        XCTAssertTrue(Throttle.isDue(last: t0, now: t0.addingTimeInterval(60), interval: 60))
        XCTAssertTrue(Throttle.isDue(last: t0, now: t0.addingTimeInterval(-5), interval: 60))   // clock went back
    }

    // MARK: L8 privacy note

    func testPrivacyNoteMentionsAppleMapTiles() {
        XCTAssertTrue(SearchPrivacy.note.contains("tiles from Apple"))
        XCTAssertTrue(SearchPrivacy.note.contains("not your exact position"))
    }
}
