import Foundation

/// A finish that could not be written because the phone was locked (the store is complete-protected, see
/// `ProtectedStorage`). The drive keeps its arrival time and options and is finished as soon as protected data is available
/// again, BEFORE any "the app was away" handling, so a run that really reached the destination is never paused,
/// marked ineligible or cancelled just because the phone was locked at the destination (R4-M1).
struct PendingFinish: Equatable {
    /// When the car arrived (the moment the finish was first asked for).
    let arrival: Date
    /// The driver had chosen "Save anyway".
    let forceSave: Bool
    /// Status text to show once saved.
    let reason: String?

    init(arrival: Date, forceSave: Bool = false, reason: String? = nil) {
        self.arrival = arrival
        self.forceSave = forceSave
        self.reason = reason
    }

    /// A second finish request while one is waiting keeps the EARLIER arrival (the first arrival is the real one; later
    /// requests come from the guard loop re-asking). "Save anyway" is kept if either asked for it.
    static func merged(existing: PendingFinish?, new: PendingFinish) -> PendingFinish {
        guard let existing else { return new }
        return PendingFinish(arrival: min(existing.arrival, new.arrival),
                             forceSave: existing.forceSave || new.forceSave,
                             reason: existing.reason ?? new.reason)
    }

    /// Run it when something is waiting, a drive is still open, and protected data is readable.
    static func shouldRun(pending: PendingFinish?, protectedDataAvailable: Bool, driveActive: Bool) -> Bool {
        pending != nil && protectedDataAvailable && driveActive
    }

    /// Track points recorded after the arrival (the app kept receiving fixes while the finish waited) are not part of the run.
    static func points(_ points: [BreadcrumbPoint], upTo arrivalOffset: TimeInterval) -> [BreadcrumbPoint] {
        points.filter { $0.t <= arrivalOffset }
    }
}

/// Runs something at most once per interval (used to re-apply file protection after saves).
enum Throttle {
    static func isDue(last: Date?, now: Date = Date(), interval: TimeInterval) -> Bool {
        guard let last else { return true }
        // A clock that went backwards counts as due.
        return now < last || now.timeIntervalSince(last) >= interval
    }
}
