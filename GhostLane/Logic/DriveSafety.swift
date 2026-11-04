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
    static let routesLockedMessage = "Pull over to edit routes. Routes are locked while a drive is being timed."
}

/// Hero text for the live ghost delta.
enum GhostDeltaStyle {
    /// Seconds. Zero or negative means ahead of the ghost (or level).
    static func isAhead(_ delta: TimeInterval) -> Bool { delta <= 0 }

    static func caption(_ delta: TimeInterval) -> String {
        isAhead(delta) ? "ahead of ghost" : "behind ghost"
    }

    /// Spoken form for VoiceOver.
    static func spoken(_ delta: TimeInterval) -> String {
        "\(Int(abs(delta).rounded())) seconds \(isAhead(delta) ? "ahead of" : "behind") your ghost"
    }

    /// Size of the delta number in points (scaled with Dynamic Type in the view).
    static let heroPointSize: Double = 72
}

/// The temporary-store state (SwiftData could not open the saved data).
enum StoreRecoveryPolicy {
    static let bannerText = "Ghost Lane could not open its saved data. Your routes and history will look empty, and nothing you record now will be kept. Your saved data was left untouched. Updating the app may fix this."
    static let cannotStartMessage = "Drives cannot be started while Ghost Lane is running without its saved data: nothing would be kept."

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
    }

    let id: UUID
    let kind: Kind
    let message: String

    init(id: UUID = UUID(), kind: Kind, message: String) {
        self.id = id
        self.kind = kind
        self.message = message
    }

    /// How long the snackbar stays (seconds). Working notices stay until resolved.
    var visibleSeconds: Double? {
        switch kind {
        case .working: return nil
        case .logged: return 6
        case .refused: return 5
        }
    }

    var canUndo: Bool { kind == .logged }

    static let loggedMessage = "Police report logged"
    static let workingMessage = "Getting a fresh GPS fix..."
    /// Said (VoiceOver) when a report is logged.
    static let loggedAnnouncement = "Police report logged. Double tap Undo to remove it."
    static func refusedMessage(_ reason: String?) -> String {
        "Nothing logged. " + (reason ?? "Try again in a moment.")
    }
}
