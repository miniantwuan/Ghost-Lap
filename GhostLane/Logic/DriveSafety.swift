import Foundation

/// Rules that keep the app safe to use while driving (docs/ui-audit.md P0s). Pure Foundation, unit tested
/// (GhostLaneTests/DriveSafetyTests.swift).
enum DriveSafety {
    /// At or above this speed (m/s, about 4.5 mph) the car counts as moving.
    static let movingSpeed: Double = 2
    /// A fix older than this (seconds) says nothing about whether the car is moving right now.
    static let freshFixSeconds: Double = 10

    /// True only if a recent fix shows the car moving. With no fix, an old fix or an unknown speed it is false, so a parked car
    /// (which receives no new fixes) is never locked out.
    static func isMoving(speed: Double?, fixAge: Double?) -> Bool {
        guard let speed, let fixAge, fixAge <= freshFixSeconds else { return false }
        return speed >= movingSpeed
    }

    /// Discarding a drive in progress is blocked while moving (and always needs a confirmation in the UI).
    static func canDiscard(speed: Double?, fixAge: Double?) -> Bool {
        !isMoving(speed: speed, fixAge: fixAge)
    }

    /// Routes cannot be added, edited, deleted or copied while a drive is being timed (typing while driving).
    static func canEditRoutes(driveActive: Bool) -> Bool { !driveActive }
    static func routesLockedMessage(for mode: ActivityMode) -> String { SessionNoun.routesLocked(mode) }
    /// Added to the banner when a drive started while an editor was open (the editor closes; its draft is not kept).
    static func editorClosedMessage(for mode: ActivityMode) -> String { SessionNoun.editorClosed(mode) }

    // MARK: Stop

    enum StopAction: Equatable {
        /// Save it, or discard it with the reason, right now.
        case finishNow
        /// Ask "Save anyway?".
        case showOffer
        /// Moving and already confirmed ("End drive?"): save it now as "Save anyway (not a ghost)".
        /// The Save anyway / Discard dialog is not opened while moving (no Discard from a glance, R4-L5).
        case saveAnywayNow
    }

    static func pullOverToStopMessage(for mode: ActivityMode) -> String { SessionNoun.pullOverToStop(mode) }

    /// Stop works at any speed. While moving, the Drive tab asks a quick "End drive?" first
    /// (`stopNeedsConfirm`), then: a run that saves is saved; one that would only get the
    /// "Save anyway?" question is saved anyway (kept in History, never a ghost), because that
    /// dialog's Discard must not be tapped while moving; one that cannot be saved ends with its
    /// reason, like a stop when parked. Parked, nothing changes.
    static func stopAction(_ decision: StopDecision, moving: Bool) -> StopAction {
        switch decision {
        case .save: return .finishNow
        case .discard: return .finishNow
        case .offerSaveAnyway: return moving ? .saveAnywayNow : .showOffer
        }
    }

    /// A Stop tap while moving asks "End drive?" (End / Keep driving) so a bump cannot end the run.
    static func stopNeedsConfirm(moving: Bool, confirmed: Bool) -> Bool { moving && !confirmed }

    /// Shown when the driver tries to discard a drive while the car is moving (coordinator and UI share it).
    static func pullOverToDiscardMessage(for mode: ActivityMode) -> String { SessionNoun.pullOverToDiscard(mode) }
}

/// How long a Drive-tab status footnote stays on screen before it is cleared (ui-audit P1-9).
enum StatusNoticePolicy {
    static let visibleSeconds: TimeInterval = 6

    static func isExpired(age: TimeInterval) -> Bool {
        age >= visibleSeconds
    }
}

/// Why a saved run is not counted toward the ghost, average or predictions.
enum NotCountedReason: Equatable {
    /// Saved with "Save anyway" after stopping away from the destination.
    case stoppedEarly
    /// The app was away during the run, or the GPS path has a long hole.
    case paused
    /// The driver chose "Don't count this run".
    case declined

    /// nil when the run counts. A counted override hides any automatic reason.
    static func of(ghostEligible: Bool, savedAnyway: Bool, override: Bool? = nil) -> NotCountedReason? {
        if ghostEligible { return nil }
        if override == false { return .declined }
        if savedAnyway { return .stoppedEarly }
        return .paused
    }

    var label: String {
        switch self {
        case .stoppedEarly: return "Not counted (stopped early)"
        case .paused: return "Not counted (paused)"
        case .declined: return "Not counted"
        }
    }

    /// Detail line for the drive screen.
    var detail: String {
        switch self {
        case .stoppedEarly: return "You stopped before the destination, so this run can't be your ghost and is not in your averages."
        case .paused: return "Ghost Lap lost GPS for part of this run, so it can't be your ghost."
        case .declined: return "You chose not to count this run toward your ghost."
        }
    }

    /// "(1 stopped early, 2 paused not counted)" for History, or nil if everything counts.
    static func summary(stoppedEarly: Int, paused: Int) -> String? {
        var parts: [String] = []
        if stoppedEarly > 0 { parts.append("\(stoppedEarly) stopped early") }
        if paused > 0 { parts.append("\(paused) paused") }
        return parts.isEmpty ? nil : "(" + parts.joined(separator: ", ") + " not counted)"
    }
}

/// Hero text for the live ghost delta.
enum GhostDeltaStyle {
    enum State: Equatable { case ahead, even, behind }

    /// Anything that displays as 0:00 (under half a second either way) is "even".
    static func state(_ delta: TimeInterval) -> State {
        if abs(delta) < 0.5 { return .even }
        return delta < 0 ? .ahead : .behind
    }

    static func isAhead(_ delta: TimeInterval) -> Bool { state(delta) == .ahead }

    static func caption(_ delta: TimeInterval) -> String {
        switch state(delta) {
        case .ahead: return "ahead of ghost"
        case .even: return "even with ghost"
        case .behind: return "behind ghost"
        }
    }

    /// Spoken form for VoiceOver.
    static func spoken(_ delta: TimeInterval) -> String {
        switch state(delta) {
        case .even: return "Even with your ghost"
        case .ahead: return "\(Int(abs(delta).rounded())) seconds ahead of your ghost"
        case .behind: return "\(Int(abs(delta).rounded())) seconds behind your ghost"
        }
    }

    /// Size of the delta number in points (scaled with Dynamic Type in the view).
    static let heroPointSize: Double = 72
}

/// The temporary-store state (SwiftData could not open the saved data).
enum StoreRecoveryPolicy {
    static let bannerText = "Ghost Lap could not open its saved data. Your routes and history will look empty, and nothing you record now will be kept. Your saved data was left untouched. Updating the app may fix this."
    static func cannotStartMessage(for mode: ActivityMode) -> String { SessionNoun.cannotStart(mode) }

    /// Shown (with the in-memory store) when the saved-data folder could not be protected or excluded from backups.
    static let insecureBannerText = "Ghost Lap could not protect its saved data on this phone (file protection or backup exclusion failed), so it is running without it. Your routes and history will look empty, and nothing you record now will be kept. Your saved data was left untouched. Updating the app may fix this."

    static func canStartDrive(storeIsTemporary: Bool) -> Bool { !storeIsTemporary }
}

/// What the report snackbar above the report button shows.
struct ReportNotice: Equatable, Identifiable {
    enum Kind: Equatable {
        /// Waiting for a fresh GPS fix.
        case working
        /// Logged; offers Undo.
        case logged
        /// Nothing was logged.
        case refused
        /// "Already logged": a tap just after the 6 s Undo snackbar went away, still inside the 10 s duplicate window.
        /// Quiet: no haptic, no VoiceOver announcement, no Undo.
        case info
    }

    let id: UUID
    let kind: Kind
    let message: String
    /// The marker just logged, so the snackbar can retag it. Nil for refusals.
    let markerID: UUID?
    let tag: MarkerTag?

    init(id: UUID = UUID(), kind: Kind, message: String,
         markerID: UUID? = nil, tag: MarkerTag? = nil) {
        self.id = id
        self.kind = kind
        self.message = message
        self.markerID = markerID
        self.tag = tag
    }

    /// How long the snackbar stays (seconds). Working notices stay until resolved.
    var visibleSeconds: Double? {
        switch kind {
        case .working: return nil
        case .logged: return 6
        case .refused: return 5
        case .info: return 2.5
        }
    }

    var canUndo: Bool { kind == .logged }

    static func loggedMessage(for tag: MarkerTag = .police) -> String {
        "\(tag.displayName) marker logged"
    }

    /// Police, the default tag — used by tests and as the fallback copy.
    static let loggedMessage = "Police marker logged"
    static let workingMessage = "Getting a fresh GPS fix..."
    /// Said (VoiceOver) when a marker is logged.
    static func loggedAnnouncement(for tag: MarkerTag = .police) -> String {
        "\(loggedMessage(for: tag)). Double tap Undo to remove it, or change the tag."
    }

    static let loggedAnnouncement = "Police marker logged. Double tap Undo to remove it, or change the tag."
    /// A duplicate tap (the report WAS logged a moment ago) must not replace the "logged + Undo" snackbar or make
    /// any haptic or announcement. Every other refusal is shown.
    static func showsRefusal(_ decision: ReportPolicy.Decision) -> Bool { decision != .duplicate }

    static let alreadyLoggedMessage = "Already logged"
    /// What a duplicate tap shows: nothing while a "logged + Undo" (or any) snackbar is still up, and the quiet
    /// "Already logged" once it has gone (taps 6 to 10 s after the report).
    static func duplicateNotice(current: ReportNotice?) -> ReportNotice? {
        current == nil ? ReportNotice(kind: .info, message: alreadyLoggedMessage) : nil
    }

    /// Only these kinds get a haptic and a VoiceOver announcement.
    var isQuiet: Bool { kind == .info }

    static func refusedMessage(_ reason: String?) -> String {
        "Nothing logged. " + (reason ?? "Try again in a moment.")
    }
}
