import Foundation

/// The first-launch tutorial: four short cards, shown once (`seenKey`), skippable, and replayable from Settings.
/// Pure Foundation so the gate and the copy are unit tested. The tutorial never asks for location; the existing
/// permission flow is unchanged.
enum Tutorial {
    /// `@AppStorage` key: true once the tutorial was finished or skipped.
    static let seenKey = "ghostlane.tutorialSeen"

    struct Card: Equatable, Identifiable {
        let id: Int
        let systemImage: String
        let title: String
        let body: String
    }

    static let cards: [Card] = [
        Card(id: 0, systemImage: "point.3.connected.trianglepath.dotted",
             title: "Pick a route and press Start",
             body: "Choose a saved route, or Free drive if you have none yet. Press Start when you leave."),
        Card(id: 1, systemImage: "figure.run",
             title: "Race your ghost",
             body: "Your ghost is your best run on that route. Green means you are ahead of it. Amber means you are behind."),
        Card(id: 2, systemImage: "hand.tap",
             title: "Hold the center tab to switch modes",
             body: "Hold the center tab, slide onto Drive, Walk/Run or Track, and let go."),
        Card(id: 3, systemImage: "mappin.and.ellipse",
             title: "Drop markers",
             body: "Tap Drop a marker during a drive to save a spot. Markers stay on this phone only."),
    ]

    /// Longest title and body, kept short so every card fits a 6.1" screen at large text (rule 6.17).
    static let maxTitleLength = 40
    static let maxBodyLength = 120

    /// VoiceOver label for one card: title, body, and "Page n of 4" as a single element.
    static func accessibilityLabel(for card: Card) -> String {
        "\(card.title). \(card.body). Page \(card.id + 1) of \(cards.count)"
    }

    /// Spoken when the page changes.
    static func pageAnnouncement(for card: Card) -> String {
        "Page \(card.id + 1) of \(cards.count)"
    }

    /// Whether to show the tutorial at launch. A UI-test run (`-uitest-demo`) never shows it unless it is asked
    /// for (`-uitest-show-tutorial`), so the other screenshots are not covered.
    ///
    /// `forced` still honors `seen`. If it ignored a completed skip, a later RootView identity reset in a
    /// `-uitest-show-tutorial` run would show the tutorial again, and Skip on the Settings replay would appear
    /// to fail (Codemagic 6b047c9070ca544c405e21b5 / aa50628: first Skip worked, the replayed one did not).
    static func shouldShow(seen: Bool, isUITest: Bool, forced: Bool) -> Bool {
        if forced { return !seen }
        if isUITest { return false }
        return !seen
    }
}
