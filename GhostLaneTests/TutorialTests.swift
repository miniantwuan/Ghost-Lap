import Foundation
import XCTest
@testable import GhostLane

/// The first-launch tutorial (build-29 notes): four plain cards, shown once, never in a UI-test run unless asked for,
/// and never about location prompts.
final class TutorialTests: XCTestCase {
    func testFourCardsInOrder() {
        XCTAssertEqual(Tutorial.cards.count, 4)
        XCTAssertEqual(Tutorial.cards.map(\.id), [0, 1, 2, 3])
        XCTAssertTrue(Tutorial.cards[0].title.contains("Start"))
        XCTAssertTrue(Tutorial.cards[0].body.contains("Free drive"))
        XCTAssertTrue(Tutorial.cards[1].title.contains("ghost"))
        XCTAssertTrue(Tutorial.cards[2].title.contains("Hold the center tab"))
        XCTAssertTrue(Tutorial.cards[3].title.contains("markers"))
    }

    func testMarkersCardSaysTheyStayOnThePhone() {
        XCTAssertTrue(Tutorial.cards[3].body.contains("stay on this phone only"))
        XCTAssertEqual(Tutorial.cards[3].systemImage, "mappin.and.ellipse")
    }

    func testGhostCardUsesTheAppsColorMeaning() {
        let body = Tutorial.cards[1].body
        XCTAssertTrue(body.contains("Green means you are ahead"))
        XCTAssertTrue(body.contains("Amber means you are behind"))
        XCTAssertFalse(body.lowercased().contains("red"))
    }

    func testCopyIsShortAndNeverAboutLocationPrompts() {
        for card in Tutorial.cards {
            XCTAssertLessThanOrEqual(card.title.count, Tutorial.maxTitleLength, card.title)
            XCTAssertLessThanOrEqual(card.body.count, Tutorial.maxBodyLength, card.body)
            let text = (card.title + " " + card.body).lowercased()
            for word in ["location", "permission", "allow", "prompt", "gps"] {
                XCTAssertFalse(text.contains(word), "card \(card.id) mentions \(word)")
            }
            XCTAssertFalse(card.systemImage.isEmpty)
        }
    }

    func testShownOnceOutsideUITests() {
        XCTAssertTrue(Tutorial.shouldShow(seen: false, isUITest: false, forced: false))
        XCTAssertFalse(Tutorial.shouldShow(seen: true, isUITest: false, forced: false))
    }

    func testUITestRunsSkipItUnlessForced() {
        XCTAssertFalse(Tutorial.shouldShow(seen: false, isUITest: true, forced: false))
        // Forced shows it only until it has been skipped or finished (`seen`).
        XCTAssertTrue(Tutorial.shouldShow(seen: false, isUITest: true, forced: true))
        XCTAssertFalse(Tutorial.shouldShow(seen: true, isUITest: true, forced: true),
                       "after Skip, a forced UI test must not show the tutorial again")
    }

    func testShowTutorialArgument() {
        XCTAssertEqual(UITestLaunch.showTutorialArgument, "-uitest-show-tutorial")
        XCTAssertTrue(UITestLaunch.wantsTutorial(["-uitest-demo", "-uitest-show-tutorial"]))
        XCTAssertFalse(UITestLaunch.wantsTutorial(["-uitest-demo"]))
    }

    func testVoiceOverCombinesTitleBodyAndPage() {
        let card = Tutorial.cards[0]
        let label = Tutorial.accessibilityLabel(for: card)
        XCTAssertTrue(label.contains(card.title), label)
        XCTAssertTrue(label.contains(card.body), label)
        XCTAssertTrue(label.contains("Page 1 of 4"), label)
        XCTAssertEqual(Tutorial.pageAnnouncement(for: Tutorial.cards[3]), "Page 4 of 4")
    }

    func testSeenKeyIsStable() {
        XCTAssertEqual(Tutorial.seenKey, "ghostlane.tutorialSeen")
    }

    func testTutorialIdentifiers() {
        XCTAssertEqual(AccessibilityID.tutorialCard(0), "tutorialCard.0")
        for id in [AccessibilityID.settingsButton, AccessibilityID.settingsScreen, AccessibilityID.tutorial,
                   AccessibilityID.tutorialSkip, AccessibilityID.tutorialNext] {
            XCTAssertTrue(AccessibilityID.all.contains(id), id)
        }
        XCTAssertTrue(AccessibilityID.all.contains("tutorialCard.3"))
    }
}
