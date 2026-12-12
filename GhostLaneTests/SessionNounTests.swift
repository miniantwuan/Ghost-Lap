import Foundation
import XCTest
@testable import GhostLane

final class SessionNounTests: XCTestCase {
    func testSingularPluralAndCapitalizedFollowTheSessionActivity() {
        XCTAssertEqual(SessionNoun.singular(ActivityMode.drive), "drive")
        XCTAssertEqual(SessionNoun.plural(ActivityMode.drive), "drives")
        XCTAssertEqual(SessionNoun.capitalized(ActivityMode.drive), "Drive")

        XCTAssertEqual(SessionNoun.singular(ActivityMode.walk), "walk")
        XCTAssertEqual(SessionNoun.plural(ActivityMode.walk), "walks")
        XCTAssertEqual(SessionNoun.capitalized(ActivityMode.walk), "Walk")

        XCTAssertEqual(SessionNoun.singular(ActivityMode.run), "run")
        XCTAssertEqual(SessionNoun.plural(ActivityMode.run), "runs")
        XCTAssertEqual(SessionNoun.capitalized(ActivityMode.run), "Run")

        XCTAssertEqual(SessionNoun.singular(ActivityMode.track), "session")
        XCTAssertEqual(SessionNoun.plural(ActivityMode.track), "sessions")
        XCTAssertEqual(SessionNoun.capitalized(ActivityMode.track), "Session")
    }

    func testAppModeOnFootUsesWalkWhenTheActivityIsUnknown() {
        XCTAssertEqual(SessionNoun.singular(AppMode.onFoot), "walk")
        XCTAssertEqual(SessionNoun.plural(AppMode.onFoot), "walks")
        XCTAssertEqual(SessionNoun.freeTitle(AppMode.onFoot), "Free walk")
        XCTAssertEqual(SessionNoun.freeTitle(ActivityMode.drive), "Free drive")
        XCTAssertEqual(SessionNoun.freeTitle(ActivityMode.track), "Free session")
        XCTAssertEqual(AppMode.onFoot.noun(count: 1), SessionNoun.singular(AppMode.onFoot))
        XCTAssertEqual(ActivityMode.walk.noun(count: 2), SessionNoun.plural(ActivityMode.walk))
    }

    func testDiscardSaveAndKeepPhrasesUseTheSessionNoun() {
        XCTAssertEqual(SessionNoun.discardThis(ActivityMode.drive), "Discard this drive?")
        XCTAssertEqual(SessionNoun.discard(ActivityMode.walk), "Discard walk")
        XCTAssertEqual(SessionNoun.discardEllipsis(ActivityMode.run), "Discard run...")
        XCTAssertEqual(SessionNoun.discard(ActivityMode.track), "Discard session")
        XCTAssertEqual(SessionNoun.keepGoing(ActivityMode.drive), "Keep driving")
        XCTAssertEqual(SessionNoun.keepGoing(ActivityMode.walk), "Keep walking")
        XCTAssertEqual(SessionNoun.keepGoing(ActivityMode.run), "Keep running")
        XCTAssertEqual(SessionNoun.keepGoing(ActivityMode.track), "Keep going")
        XCTAssertEqual(SessionNoun.saved(ActivityMode.drive), "Drive saved")
        XCTAssertEqual(SessionNoun.saved(ActivityMode.walk), "Walk saved")
        XCTAssertEqual(SessionNoun.saved(ActivityMode.track), "Session saved")
        XCTAssertEqual(SessionNoun.deleteThis(ActivityMode.walk), "Delete this walk?")
        XCTAssertEqual(SessionNoun.delete(ActivityMode.walk), "Delete walk")
        XCTAssertEqual(SessionNoun.removedFromHistory(ActivityMode.walk), "This walk will be removed from History.")
    }

    func testTooLittleOfTheRouteOfferFollowsTheSessionMode() {
        XCTAssertEqual(SessionNoun.coveredTooLittle(ActivityMode.walk), "This walk covered too little of the route.")
        XCTAssertEqual(SessionNoun.coveredTooLittle(ActivityMode.run), "This run covered too little of the route.")
        XCTAssertEqual(SessionNoun.coveredTooLittle(ActivityMode.drive), "This drive covered too little of the route.")
        XCTAssertEqual(DriveRejectReason.tooLittleDistance.offerTitle(for: ActivityMode.walk),
                       "This walk covered too little of the route.")
        XCTAssertEqual(SessionNoun.discard(ActivityMode.walk), "Discard walk")
        XCTAssertEqual(DriveRejectReason.tooLittleDistance.message(for: ActivityMode.walk),
                       "Walk not saved: it covered too little of the route.")
    }

    func testFreeWalkStopDoesNotUseTheRouteTooLittleOffer() {
        // A free session Stop goes through RouteFiling.freeDriveReject, never DrivePolicy.stopDecision,
        // so it cannot show "This walk covered too little of the route."
        XCTAssertEqual(RouteFiling.FreeDriveReject.tooLittleDistance.message,
                       "Not saved: you didn't really go anywhere.")
        XCTAssertNotEqual(RouteFiling.FreeDriveReject.tooLittleDistance.message,
                          DriveRejectReason.tooLittleDistance.offerTitle(for: ActivityMode.walk))
        XCTAssertTrue(DrivePolicy.canSaveAnyway(.tooLittleDistance),
                      "the route offer exists, but only requestStop on a route session can show it")
    }

    func testCancelAndLockCopyFollowsTheSessionMode() {
        XCTAssertTrue(DriveCancelReason.returnedToStart.message(for: ActivityMode.walk).hasPrefix("Walk cancelled:"))
        XCTAssertTrue(DriveRejectReason.noTrack.message(for: ActivityMode.run).hasPrefix("Run not saved:"))
        XCTAssertTrue(DriveCancelReason.trackingGap.message(for: ActivityMode.track).hasPrefix("Session ended:"))
        XCTAssertTrue(DriveSafety.routesLockedMessage(for: ActivityMode.walk).contains("while a walk is being timed"))
        XCTAssertEqual(DriveSafety.routesLockedMessage(for: ActivityMode.walk),
                       "Stop when it's safe to edit routes. Routes are locked while a walk is being timed.")
        XCTAssertEqual(DriveSafety.routesLockedMessage(for: ActivityMode.drive),
                       "Pull over to edit routes. Routes are locked while a drive is being timed.")
        XCTAssertTrue(DriveSafety.editorClosedMessage(for: ActivityMode.walk).hasPrefix("A walk started"))
        XCTAssertEqual(DriveSafety.pullOverToDiscardMessage(for: ActivityMode.walk),
                       "Stop when it's safe to discard this walk.")
        XCTAssertEqual(DriveSafety.pullOverToDiscardMessage(for: ActivityMode.run),
                       "Stop when it's safe to discard this run.")
        XCTAssertEqual(DriveSafety.pullOverToDiscardMessage(for: ActivityMode.track),
                       "Stop when it's safe to discard this session.")
        XCTAssertEqual(DriveSafety.pullOverToDiscardMessage(for: ActivityMode.drive),
                       "Pull over to discard this drive.")
        XCTAssertEqual(DriveSafety.pullOverToStopMessage(for: ActivityMode.walk),
                       "Stop when it's safe. Stopping here would not save a normal walk.")
        XCTAssertEqual(DriveSafety.pullOverToStopMessage(for: ActivityMode.track),
                       "Stop when it's safe. Stopping here would not save a normal session.")
        XCTAssertEqual(DriveSafety.pullOverToStopMessage(for: ActivityMode.drive),
                       "Pull over to stop. Stopping here would not save a normal run.")
        XCTAssertTrue(SessionNoun.cannotStart(ActivityMode.walk).hasPrefix("Walks cannot be started"))
        XCTAssertTrue(SessionNoun.cannotStart(ActivityMode.track).hasPrefix("Sessions cannot be started"))
        XCTAssertEqual(SessionNoun.routeDeletedNotSaved(ActivityMode.walk), "Route was deleted, so this walk wasn't saved.")
    }

    func testHistoryAndEditorPhrases() {
        XCTAssertTrue(SessionNoun.emptyHistory(appMode: .drive).contains("Drive tab"))
        XCTAssertTrue(SessionNoun.emptyHistory(appMode: .onFoot).hasPrefix("No walks yet."))
        XCTAssertTrue(SessionNoun.emptyHistory(appMode: .onFoot).contains("Walk/Run tab"))
        XCTAssertTrue(SessionNoun.emptyHistory(appMode: .track).hasPrefix("No sessions yet."))
        XCTAssertEqual(SessionNoun.detectStartAndEnd(ActivityMode.walk), "Detect walk start and end")
        XCTAssertTrue(SessionNoun.autoDetectFooter(ActivityMode.walk).hasPrefix("A walk starts when you leave"))
        XCTAssertTrue(RouteEditPolicy.historyNote(for: ActivityMode.walk).hasPrefix("Past walks stay on this route"))
        XCTAssertEqual(SessionNoun.liveMap(ActivityMode.walk), "Live walk map")
        XCTAssertEqual(SessionNoun.whole(ActivityMode.walk), "Whole walk")
    }

    func testTheRouteDeleteWarningCountsEveryKindOfSavedRun() {
        XCTAssertEqual(SessionNoun.deletesSavedOnRoute(activities: []), "Nothing is saved on this route yet.")
        XCTAssertEqual(SessionNoun.deletesSavedOnRoute(activities: [.drive]),
                       "This also deletes 1 drive saved on this route.")
        XCTAssertEqual(SessionNoun.deletesSavedOnRoute(activities: [.walk, .drive, .drive, .walk, .drive]),
                       "This also deletes 3 drives and 2 walks saved on this route.")
        XCTAssertEqual(SessionNoun.deletesSavedOnRoute(activities: [.run, .walk, .drive]),
                       "This also deletes 1 drive, 1 walk, and 1 run saved on this route.")
    }

    func testIdleAndFailedSaveMessagesNameTheSession() {
        XCTAssertTrue(SessionNoun.endedIdle(ActivityMode.walk).hasPrefix("Walk ended after 30 minutes without moving"))
        XCTAssertTrue(SessionNoun.saveFailed(ActivityMode.drive).contains("drive"))
    }
}
