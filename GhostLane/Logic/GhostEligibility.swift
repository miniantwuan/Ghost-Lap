import Foundation

/// How the app was present on screen. Mirrors SwiftUI `ScenePhase` without importing SwiftUI,
/// so Linux tests can drive it.
enum AppPresence: Equatable {
    /// In front and receiving events.
    case active
    /// Still on screen, but not receiving events: Control Center, Notification Center, a banner,
    /// Siri, an incoming-call UI, or the auto-lock dim. This is not "away".
    case inactive
    /// Off screen: another app, the Home screen, or a locked phone that has fully backgrounded us.
    case background
}

/// Whether the driver overrode automatic ghost eligibility for a saved run.
enum CountOverride: Equatable {
    case automatic
    case count
    case doNotCount

    init(_ raw: Bool?) {
        switch raw {
        case true: self = .count
        case false: self = .doNotCount
        case nil: self = .automatic
        }
    }

    var raw: Bool? {
        switch self {
        case .automatic: return nil
        case .count: return true
        case .doNotCount: return false
        }
    }

    /// Final eligibility after a user override. `.count` wins even on a saved-anyway or paused run
    /// (it becomes the ghost if it is the best). `.doNotCount` always excludes.
    func eligible(automatic: Bool) -> Bool {
        switch self {
        case .count: return true
        case .doNotCount: return false
        case .automatic: return automatic
        }
    }
}

/// Pure rules for when a run may be the ghost. Eligibility comes from the track, not from where the app was:
/// during a user-started session location updates keep running in the background (`UIBackgroundModes` `location`,
/// When In Use only), so switching to Music and back does not exclude a run whose fixes kept flowing. Only a
/// path-breaking GPS hole (`gpsGapVerdict`), a background stretch with no fixes that the track cannot bridge
/// (`AwayFixTracker`), or more than 5 minutes with no fixes (which ends the drive) excludes it. Brief `.inactive`
/// blips never matter.
enum GhostEligibility {
    /// A shorter background hop is ignored outright (the old foreground-only rule kept for tiny hops).
    static let briefAwaySeconds: TimeInterval = 15
    /// Fixes no further apart than this (seconds) "kept flowing" (CoreLocation sends about 1 Hz while a session runs).
    static let fixFlowSeconds: TimeInterval = 15
    /// A background silence up to this long (seconds) still counts when the jump across it is plausible.
    static let backgroundGapSeconds: TimeInterval = 60
    /// Matches `DrivePolicy.pauseLimitSeconds`: more than this with no fixes ends an in-progress drive.
    static let maxAwaySeconds: TimeInterval = 300
    /// A GPS jump this long, covering real distance, is a hole in the path (seconds).
    static let pathBreakSeconds: TimeInterval = 300
    /// Minimum jump length (meters) before a long GPS silence is treated as a broken path.
    /// A long sit at a light or a rest stop (almost no movement) is not a hole.
    static let pathBreakMeters: Double = 800
    /// Implied speed at or below this (m/s, about 157 mph) is still a car, not a teleport.
    static let maxPlausibleSpeed: Double = 70

    /// One no-fix silence while the app was in the background: excluded (returned as the stretch to pause) unless the
    /// fixes kept flowing (`fixFlowSeconds`) or it is at most `backgroundGapSeconds` long with a straight-line implied
    /// speed within the mode's teleport limit (`FixFilter.MotionProfile.maxImpliedSpeed`).
    static func backgroundGapBreak(from a: BreadcrumbPoint, to b: BreadcrumbPoint,
                                   maxImpliedSpeed: Double) -> DrivePause? {
        let dt = b.t - a.t
        guard dt.isFinite, dt > fixFlowSeconds else { return nil }
        if dt <= backgroundGapSeconds {
            let dist = a.geo.distance(to: b.geo)
            if dist.isFinite, dist / dt <= maxImpliedSpeed { return nil }
        }
        return DrivePause(start: a.t, end: b.t)
    }

    /// A gap between two consecutive breadcrumbs. A 20–60 s (or even a couple of minutes)
    /// highway-speed hop is ordinary GPS spacing and does not exclude the run. A long jump that
    /// covers real distance is a hole in the path and does.
    static func gpsGapVerdict(from a: BreadcrumbPoint, to b: BreadcrumbPoint) -> PauseVerdict {
        let dt = b.t - a.t
        guard dt.isFinite, dt > 0 else { return .ignore }
        let dist = a.geo.distance(to: b.geo)
        guard dist.isFinite, dist >= 0 else { return .ignore }
        if dt <= pathBreakSeconds { return .ignore }
        if dist < pathBreakMeters { return .ignore }
        return .pause
    }

    /// Scene pauses that began before arrival, plus path-breaking GPS gaps on the saved track.
    static func isAutomaticallyEligible(scenePauses: [DrivePause],
                                        points: [BreadcrumbPoint],
                                        arrivalOffset: TimeInterval) -> Bool {
        let pauses = DrivePolicy.pausesBefore(arrivalOffset: arrivalOffset, scenePauses)
        if !pauses.isEmpty { return false }
        return !hasPathBreakingGap(points)
    }

    static func hasPathBreakingGap(_ points: [BreadcrumbPoint]) -> Bool {
        guard points.count >= 2 else { return false }
        for (a, b) in zip(points, points.dropFirst()) {
            if gpsGapVerdict(from: a, to: b) != .ignore { return true }
        }
        return false
    }

    /// Combined automatic eligibility and a user override.
    static func isEligible(scenePauses: [DrivePause],
                           points: [BreadcrumbPoint],
                           arrivalOffset: TimeInterval,
                           override: CountOverride = .automatic,
                           savedAnyway: Bool = false) -> Bool {
        let automatic = !savedAnyway
            && isAutomaticallyEligible(scenePauses: scenePauses, points: points, arrivalOffset: arrivalOffset)
        return override.eligible(automatic: automatic)
    }

    /// On relaunch, only a persisted true-background timestamp is "away". The last GPS fix time
    /// is not: it can be a stale CoreLocation timestamp or a short process death, and treating it
    /// as 15 s of absence was marking foreground runs as paused.
    static func restoreAwayStart(backgroundedAt: Date?, lastFixAt: Date?) -> Date? {
        backgroundedAt
    }
}

/// What one background stretch did to the run, judged from the fixes that arrived during it.
enum AwayVerdict: Equatable {
    /// Fixes kept flowing, or the only silence was short and plausible: the run still counts.
    case counts
    /// A 15–60 s silence is still open (no fix since): the next fix decides with `backgroundGapBreak`.
    case pending
    /// The track has a hole across this stretch: no distance across it and the run cannot be the ghost.
    case pause(DrivePause)
    /// More than `GhostEligibility.maxAwaySeconds` with no fixes: the drive ends and nothing is saved.
    case end
}

/// Follows one true-background stretch of a session (times are seconds from the run's start, like breadcrumbs).
/// Fed with every accepted fix, not only stored breadcrumbs: a car waiting at a light adds no breadcrumb (they are
/// spaced by distance) but still gets fixes, and that is "fixes kept flowing". Pure and Codable (it is part of the
/// persisted `ActiveDriveState`, so a relaunch judges the same stretch).
struct AwayFixTracker: Codable, Equatable {
    /// When the app went to the background.
    var start: TimeInterval
    /// The newest accepted fix (before or during the stretch). Nil when none has arrived yet in this run.
    var lastFix: BreadcrumbPoint?
    /// The first silence during the stretch that the track cannot bridge (`GhostEligibility.backgroundGapBreak`).
    var broken: DrivePause?
    /// The longest silence between fixes during the stretch (seconds).
    var longestSilence: TimeInterval = 0
    /// Set when the app came back while a short silence was still open: the next fix settles it.
    var returnedAt: TimeInterval?

    init(start: TimeInterval, lastFix: BreadcrumbPoint?) {
        self.start = start
        self.lastFix = lastFix
    }

    /// An accepted fix arrived (`p.t` seconds from the start).
    mutating func noteFix(_ p: BreadcrumbPoint, maxImpliedSpeed: Double) {
        if let last = lastFix {
            guard p.t >= last.t else { return }
            longestSilence = max(longestSilence, p.t - max(last.t, start))
            if broken == nil {
                broken = GhostEligibility.backgroundGapBreak(from: last, to: p, maxImpliedSpeed: maxImpliedSpeed)
            }
        } else {
            longestSilence = max(longestSilence, p.t - start)
        }
        lastFix = p
    }

    /// The verdict at `now` (seconds from the run's start): on return to the screen, on relaunch, or at the finish.
    func verdict(at now: TimeInterval, maxImpliedSpeed: Double) -> AwayVerdict {
        let silenceFrom = lastFix?.t ?? start
        let open = max(0, now - max(silenceFrom, start))
        if max(open, longestSilence) > GhostEligibility.maxAwaySeconds { return .end }
        if let broken { return .pause(broken) }
        // A short hop is ignored, as before.
        if returnedAt == nil, now - start < GhostEligibility.briefAwaySeconds { return .counts }
        if open > GhostEligibility.backgroundGapSeconds { return .pause(DrivePause(start: silenceFrom, end: now)) }
        if open > GhostEligibility.fixFlowSeconds { return .pending }
        return .counts
    }

    /// The stretch to exclude when the run finishes at `arrival` with `lastPoint` as its final point (nil = counts).
    /// A silence still open at the finish is settled by the final point when it is newer than the last fix.
    func closingPause(arrival: TimeInterval, lastPoint: BreadcrumbPoint?, maxImpliedSpeed: Double) -> DrivePause? {
        var t = self
        if let p = lastPoint, p.t > (lastFix?.t ?? -.infinity), p.t <= arrival {
            t.noteFix(p, maxImpliedSpeed: maxImpliedSpeed)
        }
        switch t.verdict(at: arrival, maxImpliedSpeed: maxImpliedSpeed) {
        case .counts, .pending: return nil
        case .pause(let p): return p
        case .end: return DrivePause(start: t.lastFix?.t ?? t.start, end: arrival)
        }
    }
}

