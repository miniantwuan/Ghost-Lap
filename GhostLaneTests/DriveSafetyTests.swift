import XCTest
@testable import GhostLane

/// Group (b) (UI P0s) and the Round 2 fold-ins.
final class DriveSafetyTests: XCTestCase {
    private let policy = DrivePolicy()
    private let a = GeoPoint(latitude: 40.0, longitude: -74.0)
    private let b = GeoPoint(latitude: 40.1, longitude: -74.0)
    private var route: RouteGeometry { RouteGeometry(start: a, end: b, radius: 250) }

    // MARK: Discard is blocked while moving (P0-1)

    func testDiscardBlockedOnlyWithFreshFixShowingMotion() {
        XCTAssertFalse(DriveSafety.canDiscard(speed: 15, fixAge: 2))      // driving
        XCTAssertFalse(DriveSafety.canDiscard(speed: 2, fixAge: 10))      // exactly at the thresholds: moving
        XCTAssertTrue(DriveSafety.canDiscard(speed: 1.9, fixAge: 3))      // crawling / stopped
        XCTAssertTrue(DriveSafety.canDiscard(speed: 15, fixAge: 11))      // old fix: a parked car sends none, never lock out
        XCTAssertTrue(DriveSafety.canDiscard(speed: nil, fixAge: 1))      // unknown speed
        XCTAssertTrue(DriveSafety.canDiscard(speed: 15, fixAge: nil))     // no fix
    }

    // MARK: Routes locked mid-drive (P0-4)

    func testRoutesLockedWhileDriveActive() {
        XCTAssertFalse(DriveSafety.canEditRoutes(driveActive: true))
        XCTAssertTrue(DriveSafety.canEditRoutes(driveActive: false))
        XCTAssertTrue(DriveSafety.routesLockedMessage(for: .drive).contains("Pull over"))
    }

    func testStatusNoticeExpiresAfterSixSeconds() {
        XCTAssertEqual(StatusNoticePolicy.visibleSeconds, 6)
        XCTAssertFalse(StatusNoticePolicy.isExpired(age: 0))
        XCTAssertFalse(StatusNoticePolicy.isExpired(age: 5.9))
        XCTAssertTrue(StatusNoticePolicy.isExpired(age: 6))
        XCTAssertTrue(StatusNoticePolicy.isExpired(age: 30))
    }

    // MARK: Ghost delta hero (P0-5)

    func testGhostDeltaCaptionAndSize() {
        XCTAssertEqual(GhostDeltaStyle.heroPointSize, 72)
        XCTAssertTrue(GhostDeltaStyle.isAhead(-12))
        XCTAssertFalse(GhostDeltaStyle.isAhead(0))        // level is neither ahead nor behind (R3-L3)
        XCTAssertFalse(GhostDeltaStyle.isAhead(0.5))
        XCTAssertEqual(GhostDeltaStyle.caption(-12), "ahead of ghost")
        XCTAssertEqual(GhostDeltaStyle.caption(30), "behind ghost")
        XCTAssertEqual(GhostDeltaStyle.spoken(-45), "45 seconds ahead of your ghost")
        XCTAssertEqual(GhostDeltaStyle.spoken(7.4), "7 seconds behind your ghost")
    }

    // MARK: Report snackbar (P0-3, R2-L1)

    func testReportNoticeKinds() {
        let logged = ReportNotice(kind: .logged, message: ReportNotice.loggedMessage)
        XCTAssertTrue(logged.canUndo)
        XCTAssertEqual(logged.visibleSeconds, 6)
        let refused = ReportNotice(kind: .refused, message: ReportNotice.refusedMessage("GPS fix is out of date."))
        XCTAssertFalse(refused.canUndo)
        XCTAssertEqual(refused.visibleSeconds, 5)
        XCTAssertTrue(refused.message.hasPrefix("Nothing logged."))
        XCTAssertTrue(ReportNotice.refusedMessage(nil).hasPrefix("Nothing logged."))
        let working = ReportNotice(kind: .working, message: ReportNotice.workingMessage)
        XCTAssertNil(working.visibleSeconds)          // stays until resolved
        XCTAssertFalse(working.canUndo)
        // Two notices are never equal, so a second report restarts the snackbar timer.
        XCTAssertNotEqual(logged, ReportNotice(kind: .logged, message: ReportNotice.loggedMessage))
    }

    func testDoubleTapIsStillGuardedAndUndoClearsTheGuard() {
        // The guard: a second tap within 10 s at the same spot is a duplicate. After Undo the coordinator forgets the last
        // report (lastReport == nil), so the driver can report again at once.
        let p = ReportPolicy()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let last = (point: a, time: now.addingTimeInterval(-2))
        XCTAssertEqual(p.decide(now: now, fix: (a, now), lastReport: last), .duplicate)
        XCTAssertEqual(p.decide(now: now, fix: (a, now), lastReport: nil), .accept)
    }

    // MARK: Temporary store (R2-L3)

    func testTemporaryStoreBlocksNewDrivesAndWarnsHonestly() {
        XCTAssertFalse(StoreRecoveryPolicy.canStartDrive(storeIsTemporary: true))
        XCTAssertTrue(StoreRecoveryPolicy.canStartDrive(storeIsTemporary: false))
        XCTAssertTrue(StoreRecoveryPolicy.bannerText.contains("look empty"))
        XCTAssertTrue(StoreRecoveryPolicy.bannerText.contains("nothing you record now will be kept"))
        XCTAssertTrue(StoreRecoveryPolicy.bannerText.contains("left untouched"))
        XCTAssertFalse(StoreRecoveryPolicy.cannotStartMessage(for: .drive).isEmpty)
    }

    // MARK: Manual Stop away from the pin: Save anyway (open item)

    private func line(to f: Double, count: Int = 20, over seconds: Double = 1200) -> [BreadcrumbPoint] {
        (0..<count).map { i in
            let g = f * Double(i) / Double(count - 1)
            return BreadcrumbPoint(lat: 40.0 + 0.1 * g, lon: -74.0, t: seconds * Double(i) / Double(count - 1))
        }
    }

    func testStopAtTheDestinationSaves() {
        let c = policy.completion(duration: 1200, points: line(to: 1), route: route, typicalDuration: 1300)
        XCTAssertEqual(policy.stopDecision(c), .save)
    }

    func testStopHalfwayOffersSaveAnyway() {
        let c = policy.completion(duration: 700, points: line(to: 0.5), route: route, typicalDuration: 1300)
        XCTAssertEqual(policy.stopDecision(c), .offerSaveAnyway(.didNotReachDestination))
        XCTAssertFalse(DriveRejectReason.didNotReachDestination.offerTitle(for: .drive).isEmpty)
    }

    func testStopWithNoTrackOrImpossibleSpeedIsDiscarded() {
        XCTAssertEqual(policy.stopDecision(.rejected(.noTrack)), .discard(.noTrack))
        XCTAssertEqual(policy.stopDecision(.rejected(.impossiblyFast)), .discard(.impossiblyFast))
        XCTAssertTrue(DrivePolicy.canSaveAnyway(.tooLittleDistance))
        XCTAssertFalse(DrivePolicy.canSaveAnyway(.tooShort))
    }

    func testRunSavedAnywayIsNeverCountedOrGhost() {
        // The coordinator saves it with ghostEligible = false; the shared filter then keeps it out of everything.
        let saved = DriveRecord(departure: Date(), duration: 700, ghostEligible: false)
        let normal = DriveRecord(departure: Date(), duration: 1200)
        let stats = RouteStats(drives: [saved, normal])
        XCTAssertEqual(stats?.best, 1200)
        XCTAssertEqual(stats?.count, 1)
        XCTAssertEqual(stats?.excludedCount, 1)
        XCTAssertTrue(DrivePolicy.saveAnywayNote.contains("not counted"))
    }

    // MARK: R2-M1: an overdue drive stuck in a standstill jam is kept

    func testOverdueStandstillJamIsKeptUntilTheStallWindow() {
        let pts = line(to: 0.6, count: 40, over: 4_000)               // last breadcrumb at 4000 s
        let here = pts.last!.geo
        // Typical 30 min: cap 75 min. 77 min elapsed, car stood still for 400 s: keep (was cancelled with a 5 min window).
        XCTAssertEqual(policy.runningVerdict(elapsed: 4_400, autoStarted: false, route: route, points: pts,
                                             current: here, typicalDuration: 1_800), .keep)
        // A 25 minute standstill still keeps it.
        XCTAssertEqual(policy.runningVerdict(elapsed: 5_500, autoStarted: false, route: route, points: pts,
                                             current: here, typicalDuration: 1_800), .keep)
        // Abandoned for over 30 minutes: cancelled.
        XCTAssertEqual(policy.runningVerdict(elapsed: 5_900, autoStarted: false, route: route, points: pts,
                                             current: here, typicalDuration: 1_800), .cancel(.tooLong))
        XCTAssertGreaterThanOrEqual(policy.stallSeconds, 1_800)
    }

    // MARK: R3 fixes

    func testLevelWithGhostShowsZeroAndEvenCaption() {
        XCTAssertEqual(TimeUtils.signedDeltaString(0), "0:00")
        XCTAssertEqual(TimeUtils.signedDeltaString(0.4), "0:00")
        XCTAssertEqual(TimeUtils.signedDeltaString(-0.4), "0:00")
        XCTAssertEqual(GhostDeltaStyle.state(0), .even)
        XCTAssertEqual(GhostDeltaStyle.state(0.49), .even)
        XCTAssertEqual(GhostDeltaStyle.caption(0), "even with ghost")
        XCTAssertEqual(GhostDeltaStyle.spoken(0.2), "Even with your ghost")
        // Half a second rounds to a visible 0:01, so it is behind/ahead, consistent with the number.
        XCTAssertEqual(TimeUtils.signedDeltaString(0.5), "+0:01")
        XCTAssertEqual(GhostDeltaStyle.state(0.5), .behind)
        XCTAssertEqual(GhostDeltaStyle.state(-0.5), .ahead)
    }

    /// Dec 2026 (Anthony): Stop works at any speed, after a quick "End drive?" confirm while moving.
    /// Replaces the old "only a save is instant while moving" rule (the .blockedMoving case is gone).
    /// The Save anyway / Discard dialog still never opens while moving (R4-L5): a confirmed stop
    /// that would ask is saved anyway instead.
    func testStopWorksAtAnySpeedAfterAConfirm() {
        let offer = StopDecision.offerSaveAnyway(.didNotReachDestination)
        XCTAssertEqual(DriveSafety.stopAction(offer, moving: true), .saveAnywayNow)
        XCTAssertEqual(DriveSafety.stopAction(offer, moving: false), .showOffer)
        XCTAssertEqual(DriveSafety.stopAction(.save, moving: true), .finishNow)
        XCTAssertEqual(DriveSafety.stopAction(.discard(.noTrack), moving: true), .finishNow)
        XCTAssertEqual(DriveSafety.stopAction(.discard(.impossiblyFast), moving: true), .finishNow)
        XCTAssertEqual(DriveSafety.stopAction(.discard(.tooShort), moving: true), .finishNow)
        XCTAssertEqual(DriveSafety.stopAction(.discard(.tooShort), moving: false), .finishNow)
        XCTAssertTrue(DriveSafety.stopNeedsConfirm(moving: true, confirmed: false))
        XCTAssertFalse(DriveSafety.stopNeedsConfirm(moving: true, confirmed: true))
        XCTAssertFalse(DriveSafety.stopNeedsConfirm(moving: false, confirmed: false))
        XCTAssertTrue(DriveSafety.pullOverToStopMessage(for: .drive).hasPrefix("Pull over"))
        XCTAssertTrue(DriveSafety.pullOverToStopMessage(for: .walk).hasPrefix("Stop when it's safe"))
    }

    func testDuplicateTapIsSilentButOtherRefusalsAreShown() {
        XCTAssertFalse(ReportNotice.showsRefusal(.duplicate))
        XCTAssertTrue(ReportNotice.showsRefusal(.noFix))
        XCTAssertTrue(ReportNotice.showsRefusal(.staleFix))
    }

    func testNotCountedLabels() {
        XCTAssertNil(NotCountedReason.of(ghostEligible: true, savedAnyway: false))
        XCTAssertEqual(NotCountedReason.of(ghostEligible: false, savedAnyway: true), .stoppedEarly)
        XCTAssertEqual(NotCountedReason.of(ghostEligible: false, savedAnyway: false), .paused)
        XCTAssertEqual(NotCountedReason.stoppedEarly.label, "Not counted (stopped early)")
        XCTAssertEqual(NotCountedReason.paused.label, "Not counted (paused)")
        XCTAssertNil(NotCountedReason.summary(stoppedEarly: 0, paused: 0))
        XCTAssertEqual(NotCountedReason.summary(stoppedEarly: 1, paused: 2), "(1 stopped early, 2 paused not counted)")
        XCTAssertEqual(NotCountedReason.summary(stoppedEarly: 0, paused: 1), "(1 paused not counted)")
        XCTAssertNil(NotCountedReason.of(ghostEligible: true, savedAnyway: true, override: true),
                     "counting a saved-anyway run hides the reason")
        XCTAssertEqual(NotCountedReason.of(ghostEligible: false, savedAnyway: false, override: false), .declined)
        XCTAssertEqual(NotCountedReason.declined.label, "Not counted")
        XCTAssertTrue(NotCountedReason.declined.detail.contains("You chose not to count"))
    }

    func testEditorClosedMessage() {
        XCTAssertTrue(DriveSafety.editorClosedMessage(for: .drive).contains("Unsaved edits were not kept"))
    }
}
