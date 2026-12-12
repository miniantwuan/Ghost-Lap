import Foundation

// Rules for when a drive in progress should be cancelled, and when a finished drive may be saved.
// Pure Foundation so they are unit tested (GhostLaneTests/DrivePolicyTests.swift).
//
// Design: When In Use location only. Idle, the app uses location only while it is open; a session the user started
// keeps tracking in the background (`UIBackgroundModes` `location`, on only for the session). A drive can only be
// trusted if its fixes never stopped for long (`AwayFixTracker`, `GhostEligibility`), and it only counts if it really
// went from the start area to the destination.

/// Start, end and circle size of a route, as plain numbers.
struct RouteGeometry: Equatable {
    var start: GeoPoint
    var end: GeoPoint
    /// Geofence radius in meters (already clamped to the 100 m minimum).
    var radius: Double

    var straightLine: Double { start.distance(to: end) }
}

/// Why a drive in progress was thrown away.
enum DriveCancelReason: Equatable {
    case returnedToStart
    case noProgress
    case tooLong
    /// No GPS fix for more than `DrivePolicy.pauseLimitSeconds` (the app was closed, or location stopped while away).
    case trackingGap

    func message(for mode: ActivityMode) -> String {
        switch self {
        case .returnedToStart: return SessionNoun.cancelledReturnedToStart(mode)
        case .noProgress: return SessionNoun.cancelledNoProgress(mode)
        case .tooLong: return SessionNoun.cancelledTooLong(mode)
        case .trackingGap: return SessionNoun.endedTrackingGap(mode)
        }
    }
}

/// Why a finished drive was not saved.
enum DriveRejectReason: Equatable {
    case noTrack
    case didNotReachDestination
    case tooLittleDistance
    case tooShort
    case impossiblyFast

    func message(for mode: ActivityMode) -> String {
        switch self {
        case .noTrack: return SessionNoun.notSavedNoTrack(mode)
        case .didNotReachDestination: return SessionNoun.notSavedDidNotReach(mode)
        case .tooLittleDistance: return SessionNoun.notSavedTooLittle(mode)
        case .tooShort: return SessionNoun.notSavedTooShort(mode)
        case .impossiblyFast: return SessionNoun.notSavedTooFast(mode)
        }
    }
}

extension DriveRejectReason {
    /// Title of the "Save anyway?" question after a manual Stop.
    func offerTitle(for mode: ActivityMode) -> String {
        switch self {
        case .didNotReachDestination: return "You stopped before the destination."
        case .tooLittleDistance: return SessionNoun.coveredTooLittle(mode)
        default: return message(for: mode)
        }
    }
}

/// What a manual Stop does.
enum StopDecision: Equatable {
    /// Looks like a real run: save it normally.
    case save
    /// Stopped away from the destination (or on a clearly partial run): ask "Save anyway?". A drive saved that way is never the ghost.
    case offerSaveAnyway(DriveRejectReason)
    /// Cannot be saved at all (no track, impossible speed, ...): discard with the reason.
    case discard(DriveRejectReason)
}

enum DriveCompletion: Equatable {
    /// Reached the destination and looks like a real run. Saved, and eligible to become the ghost.
    case complete
    case rejected(DriveRejectReason)
}

enum PauseVerdict: Equatable {
    /// Away only briefly: carry on as if nothing happened.
    case ignore
    /// Away for a while: keep the drive, mark the gap, and it cannot become the ghost.
    case pause
    /// Away too long: end the drive without saving.
    case end
}

enum DriveGuardVerdict: Equatable {
    case keep
    case cancel(DriveCancelReason)
    /// Overdue, but the car is at the destination: finish and save the drive instead of deleting it.
    case finishAtDestination
}

struct DrivePolicy {
    // MARK: Saving a finished drive
    /// Never accept a drive shorter than this, even on a tiny route.
    var floorSeconds: Double = 20
    /// A drive must take at least this fraction of the route's typical (median) time.
    var minTypicalFraction: Double = 0.4
    /// The GPS track must cover at least this fraction of the straight-line distance start to end.
    var minDistanceFraction: Double = 0.6
    /// The last GPS point must be within radius * this factor (but at least `minimumEndToleranceMeters`) of the destination.
    var endToleranceFactor: Double = 1.5
    var minimumEndToleranceMeters: Double = 150
    /// Auto-stop arrival zone (m): never larger than the geofence, and capped so a 45 s
    /// stop 375–900 m out (1.5× radius / `endTolerance`) cannot end the run early (F3).
    /// `endTolerance` stays the save-match radius.
    var maxArrivalRadius: Double = 100
    /// Average speed above this is not a car (m/s, about 157 mph).
    var maxPlausibleSpeed: Double = 70

    // MARK: Watching a drive in progress
    /// A GPS silence shorter than this is ignored (seconds). Background time alone never pauses a run: a session keeps
    /// location running in the background, and only missing fixes count (`AwayFixTracker`).
    var pauseMinSeconds: Double = 15
    /// No fixes for longer than this ends the drive, and nothing is saved (seconds); on relaunch, an older last fix
    /// means the app was closed. Shorter holes the track cannot bridge pause it (never the ghost).
    var pauseLimitSeconds: Double = 300
    /// "Back at the start" only counts after this much time, so GPS jitter right after leaving is ignored.
    var returnMinSeconds: Double = 90
    /// "Back at the start" means within radius * this factor of the start point.
    var returnRadiusFactor: Double = 0.8
    /// An auto-started drive that has not moved away by now is a false start (seconds).
    var noProgressSeconds: Double = 600
    /// "Moved away" means farther from the start than max(radius * this, straight line * `noProgressRouteFraction`).
    var noProgressRadiusFactor: Double = 1.5
    var noProgressRouteFraction: Double = 0.1
    /// A drive may run this many times the typical time (or typical + `overdueExtraSeconds`, whichever is more).
    var overdueFactor: Double = 2.5
    var overdueExtraSeconds: Double = 1200
    /// With no history: at least this long, or straight line / `noHistorySpeed`.
    var noHistoryCapSeconds: Double = 5400
    var noHistorySpeed: Double = 5
    /// An overdue drive is not cancelled for being long while the car moved within this many seconds (a breadcrumb needs 20 m of movement).
    /// 30 minutes, so a standstill jam, a rail crossing or a gas stop does not delete a real run...
    var stallSeconds: Double = 1800
    /// ...until it passes this hard ceiling: max(cap * `hardCapFactor`, `hardCapMinSeconds`).
    var hardCapFactor: Double = 2
    var hardCapMinSeconds: Double = 14400

    // MARK: Loop routes (start and end in the same place)
    /// A route whose start-to-end distance is under radius * this counts as a loop and needs real movement to be saved.
    var loopStraightRadiusFactor: Double = 1
    /// A loop must cover at least radius * this many meters of path...
    var loopMinPathRadiusFactor: Double = 2
    /// ...get at least radius * this far from the start...
    var loopMinFarthestRadiusFactor: Double = 1
    /// ...and spend at least this many seconds actually moving (speed of about 1 m/s or more).
    var loopMinMovingSeconds: Double = 60

    init() {}

    // MARK: Helpers

    /// Median of past drive durations, or nil with no history.
    static func typicalDuration(of durations: [TimeInterval]) -> TimeInterval? {
        let sorted = durations.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// The longest a drive on this route may run before it is cancelled.
    func maxDuration(route: RouteGeometry, typical: TimeInterval?) -> TimeInterval {
        if let typical {
            return max(typical * overdueFactor, typical + overdueExtraSeconds)
        }
        return max(noHistoryCapSeconds, route.straightLine / max(noHistorySpeed, 0.1))
    }

    func hardCap(_ cap: TimeInterval) -> TimeInterval {
        max(cap * hardCapFactor, hardCapMinSeconds)
    }

    /// True when start and end are (nearly) the same place, so "reached the destination" proves nothing by itself.
    func isLoop(_ route: RouteGeometry) -> Bool {
        route.straightLine < route.radius * loopStraightRadiusFactor
    }

    /// Seconds spent actually moving: sums gaps between breadcrumbs (each at most 2 minutes) with a speed of about 1 m/s or more.
    static func movingSeconds(_ points: [BreadcrumbPoint]) -> Double {
        var total = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let dt = b.t - a.t
            guard dt > 0, dt <= 120 else { continue }
            if a.geo.distance(to: b.geo) / dt >= 1 { total += dt }
        }
        return total
    }

    /// What a GPS silence of `away` seconds means (relaunch check; live background stretches use `AwayFixTracker`).
    func pauseVerdict(away: TimeInterval) -> PauseVerdict {
        if away > pauseLimitSeconds { return .end }
        if away >= pauseMinSeconds { return .pause }
        return .ignore
    }

    func trackingGapExceeded(_ gapSeconds: TimeInterval) -> Bool {
        pauseVerdict(away: gapSeconds) == .end
    }

    /// A run may become the ghost only if it was never paused.
    func isGhostEligible(pauses: [DrivePause]) -> Bool {
        pauses.isEmpty
    }

    /// The pauses that belong to a drive that arrived `arrivalOffset` seconds after it started: only those that began
    /// BEFORE the arrival. A pause that starts after the car arrived (the phone locked at the destination, the app was
    /// away while the finish waited for the unlock) is not part of the drive and must not make it ineligible or cut
    /// distance from it. A pause that began before the arrival and ran past it still counts (the track has a gap).
    static func pausesBefore(arrivalOffset: TimeInterval, _ pauses: [DrivePause]) -> [DrivePause] {
        pauses.filter { $0.start < arrivalOffset }
    }

    /// Eligibility for a drive that finished at `arrivalOffset`; see `pausesBefore`.
    func isGhostEligible(pauses: [DrivePause], arrivalOffset: TimeInterval) -> Bool {
        isGhostEligible(pauses: Self.pausesBefore(arrivalOffset: arrivalOffset, pauses))
    }

    func endTolerance(route: RouteGeometry) -> Double {
        max(route.radius * endToleranceFactor, minimumEndToleranceMeters)
    }

    /// Tight auto-stop circle around the destination: `min(geofence radius, maxArrivalRadius)`.
    func arrivalRadius(route: RouteGeometry) -> Double {
        min(route.radius, maxArrivalRadius)
    }

    // MARK: Running guard

    /// Called while a drive is in progress (on every GPS fix and on a timer).
    /// - Parameters:
    ///   - points: breadcrumb recorded so far
    ///   - current: latest known position, if any
    func runningVerdict(elapsed: TimeInterval,
                        autoStarted: Bool,
                        route: RouteGeometry,
                        points: [BreadcrumbPoint],
                        current: GeoPoint?,
                        typicalDuration: TimeInterval?) -> DriveGuardVerdict {
        let cap = maxDuration(route: route, typical: typicalDuration)
        if elapsed > cap {
            // Overdue. Never delete a drive that is legitimately finishing: save it if the car is at the destination,
            // and let it run if the car is still moving (accident, snow). Only a stalled or runaway drive is cancelled.
            if let current, route.end.distance(to: current) <= endTolerance(route: route) {
                return .finishAtDestination
            }
            let sinceMove = elapsed - (points.last?.t ?? 0)
            if sinceMove >= stallSeconds || elapsed > hardCap(cap) {
                return .cancel(.tooLong)
            }
        }
        // Manual starts are the driver's own choice; only the overdue cap applies to them.
        guard autoStarted else { return .keep }

        // Back at the start: only meaningful when start and end are clearly apart.
        if route.straightLine > route.radius * 2,
           elapsed >= returnMinSeconds,
           let current,
           route.start.distance(to: current) <= route.radius * returnRadiusFactor {
            return .cancel(.returnedToStart)
        }

        if elapsed >= noProgressSeconds {
            var farthest = current.map { route.start.distance(to: $0) } ?? 0
            for p in points { farthest = max(farthest, route.start.distance(to: p.geo)) }
            let needed = max(route.radius * noProgressRadiusFactor, route.straightLine * noProgressRouteFraction)
            if farthest < needed { return .cancel(.noProgress) }
        }
        return .keep
    }

    // MARK: Saving

    /// Decides whether a finished drive is saved. Only `.complete` drives are saved,
    /// and every saved drive may become the ghost.
    func completion(duration: TimeInterval,
                    points: [BreadcrumbPoint],
                    route: RouteGeometry,
                    typicalDuration: TimeInterval?) -> DriveCompletion {
        guard points.count >= 2, let last = points.last else { return .rejected(.noTrack) }
        guard route.end.distance(to: last.geo) <= endTolerance(route: route) else {
            return .rejected(.didNotReachDestination)
        }
        let path = Breadcrumbs.length(of: points)
        guard path >= route.straightLine * minDistanceFraction else { return .rejected(.tooLittleDistance) }
        if isLoop(route) {
            // Start equals end: arriving proves nothing, so require a real trip out and back.
            let farthest = points.map { route.start.distance(to: $0.geo) }.max() ?? 0
            guard path >= route.radius * loopMinPathRadiusFactor,
                  farthest >= route.radius * loopMinFarthestRadiusFactor,
                  Self.movingSeconds(points) >= loopMinMovingSeconds else { return .rejected(.tooLittleDistance) }
        }
        let minimum = max(floorSeconds, (typicalDuration ?? 0) * minTypicalFraction)
        guard duration >= minimum else { return .rejected(.tooShort) }
        guard path / max(duration, 1) <= maxPlausibleSpeed else { return .rejected(.impossiblyFast) }
        return .complete
    }

    // MARK: Manual stop

    /// Only reasons that mean "the run was real but incomplete" may be saved anyway.
    static func canSaveAnyway(_ reason: DriveRejectReason) -> Bool {
        reason == .didNotReachDestination || reason == .tooLittleDistance
    }

    static let saveAnywayNote = "Saved, but not counted: this run did not reach the destination, so it can't be your ghost or change your averages."

    func stopDecision(_ completion: DriveCompletion) -> StopDecision {
        switch completion {
        case .complete: return .save
        case .rejected(let why): return Self.canSaveAnyway(why) ? .offerSaveAnyway(why) : .discard(why)
        }
    }

    // MARK: Arrival

    /// True when the car is inside the tight auto-stop arrival zone AND finishing now would
    /// save the drive (long enough, far enough, not a false pass). The arrival zone is
    /// `arrivalRadius` (min of the geofence and 100 m), not `endTolerance`. Fixes worse than
    /// `StartDetector.maxDecisionAccuracy` (30 m) are ignored. There is no fixed 3-minute
    /// rule: a short route finishes as soon as it is really done, and an early pass-by of a
    /// long route does not.
    /// - Parameter elapsed: seconds from the drive's start to `current`'s fix.
    /// - Parameter accuracy: CoreLocation horizontal accuracy of `current` (meters). Nil skips the accuracy gate (unit tests).
    func hasArrived(elapsed: TimeInterval,
                    points: [BreadcrumbPoint],
                    current: GeoPoint?,
                    route: RouteGeometry,
                    typicalDuration: TimeInterval?,
                    accuracy: Double? = nil) -> Bool {
        if let accuracy, !StartDetector.isDecisionAccuracy(accuracy) { return false }
        guard let current, route.end.distance(to: current) <= arrivalRadius(route: route) else { return false }
        var pts = points
        if pts.last.map({ $0.geo.distance(to: current) > 1 || $0.t < elapsed }) ?? true {
            pts.append(BreadcrumbPoint(lat: current.latitude, lon: current.longitude, t: elapsed))
        }
        return completion(duration: elapsed, points: pts, route: route, typicalDuration: typicalDuration) == .complete
    }
}

/// Ending a session that has no destination (free drive, track, a Walk/Run with a lap line, or waiting for the
/// start) when nothing is happening, so GPS and the screen are not left on for hours. Route drives already end on
/// their own (destination, or the overdue rule).
enum SessionIdleTimeout {
    /// Time without moving before the session ends. Long enough for a pit stop, a coffee or a long red light.
    static let stillSeconds: TimeInterval = 30 * 60
    /// Fixes within this distance of the last one count as not moving (GPS wander while parked).
    static let stillRadiusMeters: Double = 25

    /// When the session stopped moving: the time of the first point in the final run of points that all lie within
    /// `stillRadiusMeters` of the last point. Nil with no points.
    static func stillSinceOffset(points: [BreadcrumbPoint]) -> Double? {
        guard let last = points.last else { return nil }
        var since = last.t
        for point in points.reversed() {
            guard point.geo.distance(to: last.geo) <= stillRadiusMeters else { break }
            since = point.t
        }
        return since
    }

    /// True when a session with no destination has not moved for `stillSeconds`. `nowOffset` is seconds since the
    /// session started. A parked phone sends few or no new fixes, so the clock runs on time, not on fixes.
    static func shouldEnd(points: [BreadcrumbPoint], nowOffset: Double) -> Bool {
        guard let since = stillSinceOffset(points: points) else { return nowOffset >= stillSeconds }
        return nowOffset - since >= stillSeconds
    }

    /// Whether a session that lost GPS for too long keeps what it recorded up to the gap. Sessions with no
    /// destination (free, track, lap line) have nothing left to prove, so their laps and track are kept. A route
    /// drive that never reached its destination is not a timed run, so it is still dropped.
    static func savesUpToGap(isFreeDrive: Bool, isTrack: Bool, isWalkLap: Bool) -> Bool {
        isFreeDrive || isTrack || isWalkLap
    }
}
