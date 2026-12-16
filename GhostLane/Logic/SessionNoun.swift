import Foundation

/// User-facing words for a timed session, from the session's own mode (not the current tab).
///
/// Walk/Run is one app mode. When the stored activity is known, the noun is "walk" or "run". When only
/// `AppMode.onFoot` is known, this uses "walk", matching how new on-foot sessions are stored. Track uses
/// "session". The Drive tab's name and drive-only features stay "drive".
enum SessionNoun {
    // MARK: Words

    /// Lowercase singular: "drive", "walk", "run", "session".
    static func singular(_ mode: ActivityMode) -> String {
        switch mode {
        case .drive: return "drive"
        case .walk: return "walk"
        case .run: return "run"
        case .track: return "session"
        }
    }

    /// `AppMode.onFoot` uses "walk" (new on-foot sessions are stored as walk).
    static func singular(_ mode: AppMode) -> String { singular(mode.activity) }

    /// "drives", "walks", "runs", "sessions".
    static func plural(_ mode: ActivityMode) -> String { singular(mode) + "s" }

    static func plural(_ mode: AppMode) -> String { plural(mode.activity) }

    private static func capped(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    /// "Drive", "Walk", "Run", "Session".
    static func capitalized(_ mode: ActivityMode) -> String { capped(singular(mode)) }

    static func capitalized(_ mode: AppMode) -> String { capitalized(mode.activity) }

    /// "Free drive", "Free walk", "Free run", "Free session".
    static func freeTitle(_ mode: ActivityMode) -> String { "Free \(singular(mode))" }

    static func freeTitle(_ mode: AppMode) -> String { freeTitle(mode.activity) }

    // MARK: Stop, discard, save

    static func discardThis(_ mode: ActivityMode) -> String { "Discard this \(singular(mode))?" }

    static func discard(_ mode: ActivityMode) -> String { "Discard \(singular(mode))" }

    static func discardEllipsis(_ mode: ActivityMode) -> String { "Discard \(singular(mode))..." }

    /// Title of the quick confirm when Stop is tapped while moving.
    static func endThis(_ mode: ActivityMode) -> String { "End \(singular(mode))?" }

    static func end(_ mode: ActivityMode) -> String { "End \(singular(mode))" }

    static func keepGoing(_ mode: ActivityMode) -> String {
        switch mode {
        case .drive: return "Keep driving"
        case .walk: return "Keep walking"
        case .run: return "Keep running"
        case .track: return "Keep going"
        }
    }

    static func saved(_ mode: ActivityMode) -> String { "\(capitalized(mode)) saved" }

    static func deleteThis(_ mode: ActivityMode) -> String { "Delete this \(singular(mode))?" }

    static func delete(_ mode: ActivityMode) -> String { "Delete \(singular(mode))" }

    static func removedFromHistory(_ mode: ActivityMode) -> String {
        "This \(singular(mode)) will be removed from History."
    }

    // MARK: Maps, charts, History

    static func noRouteMap(_ mode: ActivityMode) -> String { "No route map for this \(singular(mode))." }

    static func whole(_ mode: ActivityMode) -> String { "Whole \(singular(mode))" }

    static func showsWholeAgain(_ mode: ActivityMode) -> String {
        "Shows the whole \(singular(mode)) and its numbers again"
    }

    static func zoomsToFull(_ mode: ActivityMode) -> String {
        "Zooms the map back out to the full \(singular(mode))"
    }

    static func liveMap(_ mode: ActivityMode) -> String { "Live \(singular(mode)) map" }

    static func sortCurrently(_ mode: ActivityMode, sortTitle: String) -> String {
        "Sort \(plural(mode)), currently \(sortTitle)"
    }

    /// Empty History for this app mode. The Drive sentence keeps auto-detect; other modes point at their tab.
    static func emptyHistory(appMode: AppMode) -> String {
        switch appMode {
        case .drive:
            return "No drives yet. Start one from the Drive tab, or leave your start area with auto-detect on."
        case .onFoot:
            return "No walks yet. Start one from the Walk/Run tab."
        case .track:
            return "No sessions yet. Start one from the Track tab."
        }
    }

    static func durationChartEmpty(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) duration chart. No \(plural(mode)) yet."
    }

    static func durationChartByDeparture(_ mode: ActivityMode, count: Int) -> String {
        "\(capitalized(mode)) duration by departure time, \(count) \(count == 1 ? singular(mode) : plural(mode)). Ghost is a plus, weekdays are circles, weekends are diamonds."
    }

    static func durationChartOverTime(_ mode: ActivityMode, count: Int) -> String {
        "\(capitalized(mode)) duration over time, \(count) \(count == 1 ? singular(mode) : plural(mode)). Ghost is a plus; other \(plural(mode)) are circles."
    }

    // MARK: Route editor, Routes, segments

    static func detectStartAndEnd(_ mode: ActivityMode) -> String {
        "Detect \(singular(mode)) start and end"
    }

    static func splitsOnSummary(_ mode: ActivityMode) -> String {
        "Splits on a \(singular(mode)) summary, versus your ghost if you have one."
    }

    static func autoDetectFooter(_ mode: ActivityMode) -> String {
        "A \(singular(mode)) starts when you leave the start circle and ends when you enter the destination circle, only while Ghost Lap is open."
    }

    static func historyNote(_ mode: ActivityMode) -> String {
        "Past \(plural(mode)) stay on this route and keep their times. If you move the start or destination a long way, old runs may no longer match the new commute, but they are not deleted or unmarked."
    }

    /// The delete-route warning with every saved run counted, across all modes (a route's runs are deleted with it,
    /// whichever tab they were recorded in). `activities` is each saved run's mode.
    static func deletesSavedOnRoute(activities: [ActivityMode]) -> String {
        let counts = ActivityMode.allCases.compactMap { mode -> String? in
            let n = activities.filter { $0 == mode }.count
            return n == 0 ? nil : "\(n) \(mode.noun(count: n))"
        }
        guard !counts.isEmpty else { return "Nothing is saved on this route yet." }
        let list: String
        switch counts.count {
        case 1: list = counts[0]
        case 2: list = "\(counts[0]) and \(counts[1])"
        default: list = counts.dropLast().joined(separator: ", ") + ", and " + counts[counts.count - 1]
        }
        return "This also deletes \(list) saved on this route."
    }

    static func removedFromEvery(_ mode: ActivityMode, name: String) -> String {
        "\(name) will be removed from every \(singular(mode))."
    }

    static func pinOnLine(_ mode: ActivityMode) -> String {
        "Pin needs to be on the \(singular(mode))'s line."
    }

    static func segmentIntro(_ mode: ActivityMode) -> String {
        "Time any stretch of road. Ghost Lap times every \(singular(mode)) that passes through it, so you can see which way is fastest."
    }

    // MARK: Cancel / reject / lock

    static func cancelledReturnedToStart(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) cancelled: you came back to the start, so it looked like a false start. Nothing was saved."
    }

    static func cancelledNoProgress(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) cancelled: you never got far from the start. Nothing was saved."
    }

    static func cancelledTooLong(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) cancelled: it ran far longer than this route normally takes. Nothing was saved."
    }

    /// A session with no destination (free, track, lap line) that lost GPS for over 5 minutes: kept up to the gap.
    static func endedTrackingGapSaved(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) ended: Ghost Lap got no GPS for more than 5 minutes, so it was saved up to the last GPS reading."
    }

    /// A route run whose saved track had already reached the destination when Ghost Lap was closed, saved at its
    /// arrival when the app opened again (`ArrivalTail.restoredFinish`).
    static func savedAfterClosedAtDestination(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) saved: Ghost Lap was closed after you reached the destination, so it was saved at your arrival."
    }

    /// A session with no destination that stayed in one place for `SessionIdleTimeout.stillSeconds`.
    static func endedIdle(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) ended after 30 minutes without moving. It was saved up to when you stopped."
    }

    /// Waiting for the start that went on for `SessionIdleTimeout.stillSeconds` without moving.
    static func endedIdleWaiting(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) ended: you didn't move for 30 minutes while it waited for the start."
    }

    /// The store refused a finished session. The snapshot is kept so the next launch tries again.
    static func saveFailed(_ mode: ActivityMode) -> String {
        "Ghost Lap couldn't save this \(singular(mode)) to your phone's storage. It will try again the next time the app opens."
    }

    static func endedTrackingGap(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) ended: Ghost Lap got no GPS for more than 5 minutes, so the run has a hole in it. Nothing was saved."
    }

    static func notSavedNoTrack(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) not saved: no GPS track was recorded."
    }

    static func notSavedDidNotReach(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) not saved: it did not reach the destination."
    }

    static func notSavedTooLittle(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) not saved: it covered too little of the route."
    }

    static func notSavedTooShort(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) not saved: it was far shorter than this route normally takes."
    }

    static func notSavedTooFast(_ mode: ActivityMode) -> String {
        "\(capitalized(mode)) not saved: the GPS track did not add up (too fast)."
    }

    /// Title of the "Save anyway?" question when a route session covered too little of the route.
    static func coveredTooLittle(_ mode: ActivityMode) -> String {
        "This \(singular(mode)) covered too little of the route."
    }

    /// "Pull over" on a drive; "Stop when it's safe" on a walk, run or track session.
    static func stopWhenSafePrefix(_ mode: ActivityMode) -> String {
        switch mode {
        case .drive: return "Pull over"
        case .walk, .run, .track: return "Stop when it's safe"
        }
    }

    static func pullOverToDiscard(_ mode: ActivityMode) -> String {
        "\(stopWhenSafePrefix(mode)) to discard this \(singular(mode))."
    }

    static func routesLocked(_ mode: ActivityMode) -> String {
        "\(stopWhenSafePrefix(mode)) to edit routes. Routes are locked while a \(singular(mode)) is being timed."
    }

    /// Shown when Stop is refused because the user is still moving.
    static func pullOverToStop(_ mode: ActivityMode) -> String {
        switch mode {
        case .drive:
            return "Pull over to stop. Stopping here would not save a normal run."
        case .walk, .run, .track:
            return "Stop when it's safe. Stopping here would not save a normal \(singular(mode))."
        }
    }

    static func editorClosed(_ mode: ActivityMode) -> String {
        "A \(singular(mode)) started, so the route editor was closed. Unsaved edits were not kept."
    }

    static func cannotStart(_ mode: ActivityMode) -> String {
        "\(capped(plural(mode))) cannot be started while Ghost Lap is running without its saved data: nothing would be kept."
    }

    static func routeDeletedNotSaved(_ mode: ActivityMode) -> String {
        "Route was deleted, so this \(singular(mode)) wasn't saved."
    }
}
