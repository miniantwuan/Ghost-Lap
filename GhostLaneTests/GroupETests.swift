import XCTest
@testable import GhostLane

/// Group (e): App Intent speech mapping and the report lock guard (`docs/phase2-group-e.md`).
final class GroupETests: XCTestCase {
    func testLockGuardRefusesWhileProtectedDataIsUnavailable() {
        XCTAssertFalse(ReportIntentSpeech.canWrite(protectedDataAvailable: false))
        XCTAssertTrue(ReportIntentSpeech.canWrite(protectedDataAvailable: true))
        // Lock wins even if a "logged" notice is somehow present: never invent a write.
        let logged = ReportNotice(kind: .logged, message: ReportNotice.loggedMessage)
        XCTAssertEqual(ReportIntentSpeech.spoken(protectedDataAvailable: false, notice: logged),
                       ReportIntentSpeech.lockedMessage)
        XCTAssertEqual(ReportIntentSpeech.spoken(protectedDataAvailable: false, notice: nil),
                       ReportIntentSpeech.lockedMessage)
    }

    func testSpokenConfirmationAndRefusalReasons() {
        XCTAssertEqual(ReportIntentSpeech.reply(for: .accept), "Police report logged")
        XCTAssertEqual(ReportIntentSpeech.reply(for: .noFix), ReportPolicy.Decision.noFix.message)
        XCTAssertEqual(ReportIntentSpeech.reply(for: .staleFix), ReportPolicy.Decision.staleFix.message)
        XCTAssertEqual(ReportIntentSpeech.reply(for: .duplicate), ReportPolicy.Decision.duplicate.message)
        XCTAssertEqual(ReportIntentSpeech.spoken(protectedDataAvailable: true,
                                                notice: ReportNotice(kind: .logged, message: ReportNotice.loggedMessage)),
                       ReportNotice.loggedMessage)
        XCTAssertEqual(ReportIntentSpeech.spoken(protectedDataAvailable: true,
                                                notice: ReportNotice(kind: .info, message: ReportNotice.alreadyLoggedMessage)),
                       ReportNotice.alreadyLoggedMessage)
        XCTAssertEqual(ReportIntentSpeech.spoken(protectedDataAvailable: true, notice: nil),
                       ReportNotice.refusedMessage(nil))
    }

    func testSpokenRepliesNeverIncludeCoordinates() {
        let replies = [
            ReportIntentSpeech.lockedMessage,
            ReportIntentSpeech.notReadyMessage,
            ReportIntentSpeech.reply(for: .accept),
            ReportIntentSpeech.reply(for: .noFix),
            ReportIntentSpeech.reply(for: .staleFix),
            ReportIntentSpeech.reply(for: .duplicate),
            ReportNotice.loggedMessage,
            ReportNotice.workingMessage,
            ReportNotice.refusedMessage(ReportPolicy.Decision.noFix.message),
            ReportIntentSpeech.spoken(protectedDataAvailable: true, notice: nil),
        ]
        for text in replies {
            XCTAssertNil(text.range(of: #"-?\d+\.\d+"#, options: .regularExpression), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("latitude"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("longitude"), text)
            XCTAssertFalse(text.contains("°"), text)
        }
    }

    func testSpokenWarningCueDropsHeadsUp() {
        XCTAssertFalse(WarningCue.spokenText.contains("Heads up"))
        XCTAssertEqual(WarningCue.spokenText, "Police reported near here before.")
        XCTAssertLessThan(WarningCue.spokenText.count, 60)
    }
}
