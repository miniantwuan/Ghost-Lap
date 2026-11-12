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

/// Pure rules for when a run may be the ghost: only true `.background` time, or a GPS hole long
/// enough to break the path, should exclude it. Brief `.inactive` blips and ordinary highway-speed
/// spacing between fixes must not.
enum GhostEligibility {
    /// Matches `DrivePolicy.pauseMinSeconds`: a shorter background hop is ignored.
    static let briefAwaySeconds: TimeInterval = 15
    /// Matches `DrivePolicy.pauseLimitSeconds`: longer than this ends an in-progress drive.
    static let maxAwaySeconds: TimeInterval = 300
    /// A GPS jump this long, covering real distance, is a hole in the path (seconds).
    static let pathBreakSeconds: TimeInterval = 300
    /// Minimum jump length (meters) before a long GPS silence is treated as a broken path.
    /// A long sit at a light or a rest stop (almost no movement) is not a hole.
    static let pathBreakMeters: Double = 800
    /// Implied speed at or below this (m/s, about 157 mph) is still a car, not a teleport.
    static let maxPlausibleSpeed: Double = 70

    /// What to do when the scene spent `duration` seconds in `presence`.
    /// `.inactive` and `.active` are always ignored, even if they last minutes.
    static func sceneVerdict(presence: AppPresence, duration: TimeInterval) -> PauseVerdict {
        guard presence == .background else { return .ignore }
        if duration > maxAwaySeconds { return .end }
        if duration >= briefAwaySeconds { return .pause }
        return .ignore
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
