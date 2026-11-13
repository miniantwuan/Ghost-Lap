import Foundation

/// Rules for the one-tap police report: use only a fresh GPS fix, and ignore double taps.
/// Reports never leave the phone; this only decides whether a tap is logged.
struct ReportPolicy {
    /// A GPS fix older than this is not used for a report (seconds).
    var maxFixAgeSeconds: Double = 15
    /// A phone that is not moving gets no new fixes (the location manager only reports every 10 m), so an older fix is fine
    /// if the last speed was about zero and it is not older than this many seconds.
    var stationaryMaxFixAgeSeconds: Double = 120
    /// "About zero" speed, in m/s.
    var stationarySpeedMax: Double = 1
    /// A second tap within this many seconds at about the same spot is ignored.
    var debounceSeconds: Double = 10
    /// "About the same spot" in meters.
    var sameSpotMeters: Double = 150

    init() {}

    enum Decision: Equatable {
        case accept
        case noFix
        case staleFix
        case duplicate

        /// True when asking the GPS for one fresh fix could turn this refusal into an accept.
        var needsFreshFix: Bool { self == .noFix || self == .staleFix }

        var message: String? {
            switch self {
            case .accept: return nil
            case .noFix: return "No GPS fix yet. Try again in a moment."
            case .staleFix: return "GPS fix is out of date. Try again in a moment."
            case .duplicate: return "Already logged a moment ago."
            }
        }
    }

    func decide(now: Date,
                fix: (point: GeoPoint, time: Date)?,
                speed: Double? = nil,
                lastReport: (point: GeoPoint, time: Date)?) -> Decision {
        guard let fix else { return .noFix }
        let age = now.timeIntervalSince(fix.time)
        if age > maxFixAgeSeconds {
            // Old fix: still usable only if the phone was standing still when it was taken.
            let stationary = (speed ?? .infinity) <= stationarySpeedMax
            if !(stationary && age <= stationaryMaxFixAgeSeconds) { return .staleFix }
        }
        if let last = lastReport,
           now.timeIntervalSince(last.time) < debounceSeconds,
           last.point.distance(to: fix.point) <= sameSpotMeters {
            return .duplicate
        }
        return .accept
    }
}

/// What is said out loud when a saved police spot is near and the app is open. Short on purpose: the driver must not look at the phone.
enum WarningCue {
    static let spokenText = "Police reported near here before."

    static func spokenText(for tag: MarkerTag) -> String {
        switch tag {
        case .police: return spokenText
        case .speedTrap: return "Speed trap reported near here before."
        default: return "\(tag.displayName) reported near here before."
        }
    }

    /// Headline of the warning card: "Police spot ~400 m". The distance is rounded down to 100 m, never below 100.
    static func headline(distanceMeters: Double, tag: MarkerTag = .police) -> String {
        "\(tag.displayName) spot ~\(max(100, Int(distanceMeters / 100) * 100)) m"
    }
}

/// Spoken and Siri-dialog wording for a police report (the App Intent and the lock guard). Never includes a coordinate.
enum ReportIntentSpeech {
    /// Spoken when the store cannot be written because the phone is locked.
    static let lockedMessage = "Unlock your phone to drop a marker."
    static let notReadyMessage = "Ghost Lap is not ready yet."

    /// A report writes to the store, so it must not run while protected data is unavailable.
    static func canWrite(protectedDataAvailable: Bool) -> Bool { protectedDataAvailable }

    /// Short confirmation or refusal for Siri and the dialog. Lock always wins.
    static func spoken(protectedDataAvailable: Bool, notice: ReportNotice?) -> String {
        guard canWrite(protectedDataAvailable: protectedDataAvailable) else { return lockedMessage }
        guard let notice else { return ReportNotice.refusedMessage(nil) }
        switch notice.kind {
        case .logged: return notice.message
        case .working: return ReportNotice.workingMessage
        case .refused, .info: return notice.message
        }
    }

    /// Maps a `ReportPolicy` decision to the spoken confirmation or reason (no coordinates).
    static func reply(for decision: ReportPolicy.Decision) -> String {
        switch decision {
        case .accept: return ReportNotice.loggedMessage(for: .police)
        case .noFix, .staleFix, .duplicate: return decision.message ?? ReportNotice.refusedMessage(nil)
        }
    }
}
