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
    /// `forced` still honors `seen`. This is only the launch *gate* for `TutorialSession.considerLaunch`;
    /// the session is the source of truth for what is on screen, so Skip cannot be undone by a later
    /// `shouldShow` flip (including `-uitest-show-tutorial` still being set).
    static func shouldShow(seen: Bool, isUITest: Bool, forced: Bool) -> Bool {
        if forced { return !seen }
        if isUITest { return false }
        return !seen
    }
}

/// What the one RootView tutorial cover is showing. Settings never presents the tutorial itself: a
/// fullScreenCover from the Settings sheet does not reliably dismiss (test14, first Skip works,
/// replay Skip is tapped and the cover stays: Codemagic 6b047c9070ca544c405e21b5 / aa50628 and
/// 6b048f2fe9d4e74857e46f2e / e667f32).
enum TutorialPresentation: Equatable {
    case none
    case launch
    case replay
}

/// Explicit presentation state for the tutorial. `considerLaunch` runs once at start; Skip / Get
/// started call `finish()`; Settings calls `requestReplay()` and closes, then `settingsDidDismiss()`
/// presents the replay from RootView.
struct TutorialSession: Equatable {
    var presentation: TutorialPresentation = .none
    private(set) var pendingReplay = false
    var seen: Bool

    init(seen: Bool = false) {
        self.seen = seen
    }

    var isPresented: Bool { presentation != .none }

    /// Offer the first-launch cover. After `finish()`, this never returns to `.launch`, even if
    /// `shouldShow` is still true (the forced UI-test argument stays set after Skip).
    mutating func considerLaunch(shouldShow: Bool) {
        guard presentation == .none, !pendingReplay, !seen, shouldShow else { return }
        presentation = .launch
    }

    /// Skip or Get started: hide the cover and mark the tutorial seen.
    mutating func finish() {
        presentation = .none
        pendingReplay = false
        seen = true
    }

    /// User tapped "Show the tutorial" in Settings. Close the Settings sheet first; the cover is
    /// presented from RootView in `settingsDidDismiss()` so it is not nested in the sheet.
    mutating func requestReplay() {
        pendingReplay = true
        presentation = .none
    }

    mutating func settingsDidDismiss() {
        guard pendingReplay else { return }
        pendingReplay = false
        presentation = .replay
    }
}
