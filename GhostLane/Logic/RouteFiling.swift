import Foundation

/// Filing runs under routes after the fact (docs/free-drives.md): free drives (started with no route), a route drive
/// that ended somewhere else, and History's edit actions (move, new route, mark as alternate). Pure Foundation, unit
/// tested; `Services/DriveFiling.swift` applies the results to SwiftData.
///
/// Matching reuses the drive rules' own circles, so "matches a route" means exactly what timing a run on it means:
/// the first fix inside the route's start circle (`StartGate.isInside`, radius = the geofence radius, at least 100 m)
/// and the last fix within the arrival tolerance of its destination (`DrivePolicy.endTolerance`, 1.5 x radius, at
/// least 150 m).
enum RouteFiling {
    /// A route as plain values (tracks are never candidates: a track session belongs to its track).
    struct Candidate: Equatable {
        var id: UUID
        var name: String
        var geometry: RouteGeometry
        var isTrack: Bool = false
    }

    static func startMatches(_ start: GeoPoint, _ route: RouteGeometry) -> Bool {
        StartGate.isInside(start, route: route)
    }

    static func endMatches(_ end: GeoPoint, _ route: RouteGeometry, policy: DrivePolicy = DrivePolicy()) -> Bool {
        route.end.distance(to: end) <= policy.endTolerance(route: route)
    }

    static func matches(start: GeoPoint, end: GeoPoint, route: RouteGeometry, policy: DrivePolicy = DrivePolicy()) -> Bool {
        startMatches(start, route) && endMatches(end, route, policy: policy)
    }

    /// The route whose start and destination both match, closest first (sum of the two distances). Nil if none.
    static func matchingRoute(start: GeoPoint, end: GeoPoint, among routes: [Candidate], excluding: UUID? = nil,
                              policy: DrivePolicy = DrivePolicy()) -> Candidate? {
        routes
            .filter { !$0.isTrack && $0.id != excluding }
            .filter { matches(start: start, end: end, route: $0.geometry, policy: policy) }
            .min { score($0, start, end) < score($1, start, end) }
    }

    private static func score(_ c: Candidate, _ start: GeoPoint, _ end: GeoPoint) -> Double {
        c.geometry.start.distance(to: start) + c.geometry.end.distance(to: end)
    }

    // MARK: Free drive

    enum FreeDriveOutcome: Equatable {
        /// Start and end match this route: file it there as a normal run.
        case fileUnder(Candidate)
        /// Nothing matches: offer to save a new route from the first and last fix, with this run as its first run.
        case offerNewRoute(start: GeoPoint, end: GeoPoint)
    }

    /// Nil when the run has no fix at all.
    static func freeDriveOutcome(points: [BreadcrumbPoint], routes: [Candidate],
                                 policy: DrivePolicy = DrivePolicy()) -> FreeDriveOutcome? {
        guard let first = points.first?.geo, let last = points.last?.geo else { return nil }
        if let route = matchingRoute(start: first, end: last, among: routes, policy: policy) {
            return .fileUnder(route)
        }
        return .offerNewRoute(start: first, end: last)
    }

    /// Why a free drive (no route, so no destination) is not kept.
    enum FreeDriveReject: Equatable {
        case noTrack, tooShort, tooLittleDistance, impossiblyFast

        var message: String {
            switch self {
            case .noTrack: return "Not saved: there was no GPS track."
            case .tooShort: return "Not saved: that was too short to time."
            case .tooLittleDistance: return "Not saved: you didn't really go anywhere."
            case .impossiblyFast: return "Not saved: the GPS track looks wrong (impossibly fast)."
            }
        }
    }

    /// Minimum path (m) of a free run worth keeping: a car must really go somewhere; on foot a short loop is fine.
    static func freeMinimumMeters(onFoot: Bool) -> Double { onFoot ? 100 : 300 }

    /// A free run is kept when it has a track, lasted the drive rules' floor, covered a minimum path and was not
    /// impossibly fast. There is no destination to check.
    static func freeDriveReject(duration: TimeInterval, points: [BreadcrumbPoint], onFoot: Bool,
                                policy: DrivePolicy = DrivePolicy()) -> FreeDriveReject? {
        guard points.count >= 2 else { return .noTrack }
        guard duration >= policy.floorSeconds else { return .tooShort }
        let path = Breadcrumbs.length(of: points)
        guard path >= freeMinimumMeters(onFoot: onFoot) else { return .tooLittleDistance }
        guard path / max(duration, 1) <= policy.maxPlausibleSpeed else { return .impossiblyFast }
        return nil
    }

    // MARK: A route drive that ended away from its destination

    enum EndMismatchDecision: Equatable {
        /// The run started and ended at another route's start and destination: offer to save it there.
        case offerMove(to: Candidate)
        /// Nothing else matches: offer "Save as new route", or keep it on this route (saved anyway, not counted).
        case offerNewRouteOrKeep
    }

    static func endMismatch(start: GeoPoint, end: GeoPoint, currentRouteID: UUID, routes: [Candidate],
                            policy: DrivePolicy = DrivePolicy()) -> EndMismatchDecision {
        if let other = matchingRoute(start: start, end: end, among: routes, excluding: currentRouteID, policy: policy) {
            return .offerMove(to: other)
        }
        return .offerNewRouteOrKeep
    }

    // MARK: Move and recompute

    /// What a saved run looks like on its (new) route.
    struct Filed: Equatable {
        var ghostEligible: Bool
        var savedAnyway: Bool
        var alternateGroupId: UUID?
        var splitMeters: Double?
        var rejoinMeters: Double?
    }

    /// Recomputes eligibility and the alternate group of `points` filed under `route`.
    /// - Parameters:
    ///   - trackHadHole: the run was "paused" before (a hole in its track): that does not depend on the route, so it
    ///     stays. A run that was only "stopped early" gets a fresh look (its track is re-checked for path breaks).
    ///   - countOverride: the driver's Count / Don't count choice, kept.
    ///   - usual: the route's usual path for this mode (its ghost, never this run itself).
    ///   - existing: the route's alternate branches (prototype points per group), to reuse a group id.
    ///   - forceAlternate: "Mark as alternate": a new group when no branch is detected.
    static func refile(points: [BreadcrumbPoint], duration: TimeInterval, trackHadHole: Bool, countOverride: Bool?,
                       route: RouteGeometry, typicalDuration: TimeInterval?, usual: [BreadcrumbPoint],
                       existing: [AlternateRoutes.ExistingBranch], forceAlternate: Bool = false,
                       newGroupID: UUID = UUID(), policy: DrivePolicy = DrivePolicy(),
                       sessionHadDestination: Bool = true) -> Filed {
        // A free session (or the first run of a route made from that run) has no destination to miss.
        // Manual start and stop counts unless the GPS path itself is broken. A routed run that
        // genuinely stops short is still "stopped early".
        let trackOK = !trackHadHole && !GhostEligibility.hasPathBreakingGap(points)
        let complete: Bool
        if sessionHadDestination {
            complete = policy.completion(duration: duration, points: points, route: route,
                                         typicalDuration: typicalDuration) == .complete
        } else {
            complete = true
        }
        let automatic = trackOK && complete
        let eligible = CountOverride(countOverride).eligible(automatic: automatic)
        var filed = Filed(ghostEligible: eligible, savedAnyway: sessionHadDestination && !complete,
                          alternateGroupId: nil, splitMeters: nil, rejoinMeters: nil)
        if let assignment = AlternateRoutes.assignment(drive: points, usual: usual, existing: existing) {
            filed.alternateGroupId = assignment.groupId
            filed.splitMeters = assignment.detection.splitMeters
            filed.rejoinMeters = assignment.detection.rejoinMeters
        } else if forceAlternate {
            // No branch detected against the usual path (or no usual path yet): its own new group.
            filed.alternateGroupId = newGroupID
        }
        return filed
    }

    /// Whether a saved run was "paused" (a hole in its track), as opposed to stopped early or declined.
    static func trackHadHole(ghostEligible: Bool, savedAnyway: Bool, countOverride: Bool?) -> Bool {
        NotCountedReason.of(ghostEligible: ghostEligible, savedAnyway: savedAnyway, override: countOverride) == .paused
    }

    /// Default name for a route made from a run: "Free drive, Nov 18".
    static func suggestedName(mode: ActivityMode, date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return "Free \(mode.noun(count: 1)), \(f.string(from: date))"
    }

    /// A route name as typed: trimmed, at most 40 characters; empty falls back to `fallback`.
    static func cleanName(_ typed: String, fallback: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(40))
    }
}
