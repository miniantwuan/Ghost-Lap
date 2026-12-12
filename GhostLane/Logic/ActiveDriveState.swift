import Foundation

/// Persisted snapshot of a drive in progress, so a relaunch can resume it.
/// Pure Foundation (unit tested). Older snapshots that lack newer keys still decode.
struct ActiveDriveState: Codable, Equatable {
    var routeID: UUID
    var routeName: String
    var startedAt: Date
    var autoStarted: Bool
    var points: [BreadcrumbPoint]
    var distanceMeters: Double
    /// Time of the last GPS fix when this snapshot was saved. A relaunch only resumes a drive if this is recent
    /// (the session tracks in the background, so an old last fix means the app was closed and the run has a hole).
    var lastFixAt: Date?
    /// Stretches where the track has a hole (no fixes while the app was away, see `AwayFixTracker`). A run with any
    /// pause cannot become the ghost, and no distance is credited across one.
    var pauses: [DrivePause]
    /// When the scene last went to true `.background` during this drive. Nil if the app was on
    /// screen (active or inactive). Optional so older snapshots still decode. Used on relaunch so a
    /// stale GPS timestamp is not mistaken for the app having been away.
    var backgroundedAt: Date?
    /// Manual Start was tapped outside the start circle: the official clock and track have not begun.
    /// Optional so older snapshots still decode (false). Waiting is not a pause and not away time.
    var waitingForStart: Bool
    /// The background stretch in progress (or one whose short no-fix silence waits for the next fix). Optional so
    /// older snapshots still decode (nil).
    var away: AwayFixTracker?
    /// Started with no route ("Free drive"): `routeID` is a placeholder that matches no saved route. There is no
    /// destination, ghost or runaway guard; Stop files it (`RouteFiling`). Optional in stored data (false).
    var isFreeDrive: Bool = false
    /// Optional Walk/Run lap line for this session (JSON `TrackLayout` with `isTrackCircuit == false`).
    /// Not used in Track mode. Optional so older snapshots still decode.
    var walkLapData: Data? = nil
    /// Kalman-smoothed positions in lockstep with `points` (same count and `t`), for the drawn path
    /// and the distance readout. Not persisted: a resumed snapshot starts from a copy of `points`.
    var smoothed: [BreadcrumbPoint] = []
    /// Length of `smoothed` (no distance across a pause). `distanceMeters` stays the raw-track length,
    /// which the live ghost gap uses because ghost profiles are built from raw breadcrumbs.
    var smoothedDistanceMeters: Double = 0
    /// `ActivityMode` raw value of this run (`nil` = drive). Optional so older snapshots still decode (as drives).
    var activityRaw: String?
    /// The newest accepted fix, even one closer than the breadcrumb spacing (so auto-pause sees a stop while no new
    /// points are stored). Not persisted.
    var tail: BreadcrumbPoint?
    /// Session offset of the first accepted still fix (`speed < ArrivalTail.stopSpeed`), reset
    /// on any moving fix. Used so the 45 s auto-stop clock starts when the car actually stopped,
    /// not at the last stored braking breadcrumb (F5). Not persisted.
    var stillSince: TimeInterval? = nil
    /// Set only on a snapshot kept because the store refused the finished session: when it arrived.
    var unsavedArrival: Date? = nil

    init(routeID: UUID, routeName: String, startedAt: Date, autoStarted: Bool,
         points: [BreadcrumbPoint] = [], distanceMeters: Double = 0,
         lastFixAt: Date? = nil, pauses: [DrivePause] = [], backgroundedAt: Date? = nil,
         waitingForStart: Bool = false, activityRaw: String? = nil, isFreeDrive: Bool = false,
         walkLapData: Data? = nil) {
        self.routeID = routeID
        self.routeName = routeName
        self.startedAt = startedAt
        self.autoStarted = autoStarted
        self.points = points
        self.distanceMeters = distanceMeters
        self.lastFixAt = lastFixAt
        self.pauses = pauses
        self.backgroundedAt = backgroundedAt
        self.waitingForStart = waitingForStart
        self.smoothed = points
        self.smoothedDistanceMeters = distanceMeters
        self.activityRaw = activityRaw
        self.isFreeDrive = isFreeDrive
        self.walkLapData = walkLapData
    }

    /// This run's mode (`nil` or unknown = drive).
    var mode: ActivityMode { ActivityMode(raw: activityRaw) }

    /// Walk/Run lap line for this session, if the user set one.
    var walkLapLayout: TrackLayout? {
        get { TrackLayout.decode(walkLapData) }
        set { walkLapData = newValue?.encoded() }
    }

    private enum CodingKeys: String, CodingKey {
        case routeID, routeName, startedAt, autoStarted, points, distanceMeters, lastFixAt, pauses, backgroundedAt, waitingForStart
        case smoothedDistanceMeters
        case activityRaw
        case away
        case isFreeDrive
        case walkLapData
        case unsavedArrival
    }

    /// Newer keys are optional in stored data (older snapshots omit them).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routeID = try c.decode(UUID.self, forKey: .routeID)
        routeName = try c.decode(String.self, forKey: .routeName)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        autoStarted = try c.decode(Bool.self, forKey: .autoStarted)
        points = try c.decodeIfPresent([BreadcrumbPoint].self, forKey: .points) ?? []
        distanceMeters = try c.decodeIfPresent(Double.self, forKey: .distanceMeters) ?? 0
        lastFixAt = try c.decodeIfPresent(Date.self, forKey: .lastFixAt)
        pauses = try c.decodeIfPresent([DrivePause].self, forKey: .pauses) ?? []
        backgroundedAt = try c.decodeIfPresent(Date.self, forKey: .backgroundedAt)
        waitingForStart = try c.decodeIfPresent(Bool.self, forKey: .waitingForStart) ?? false
        smoothed = points
        smoothedDistanceMeters = try c.decodeIfPresent(Double.self, forKey: .smoothedDistanceMeters) ?? distanceMeters
        activityRaw = try c.decodeIfPresent(String.self, forKey: .activityRaw)
        away = try c.decodeIfPresent(AwayFixTracker.self, forKey: .away)
        isFreeDrive = try c.decodeIfPresent(Bool.self, forKey: .isFreeDrive) ?? false
        walkLapData = try c.decodeIfPresent(Data.self, forKey: .walkLapData)
        unsavedArrival = try c.decodeIfPresent(Date.self, forKey: .unsavedArrival)
        stillSince = nil
    }

    /// Replace the track (the official start at A): raw and smoothed restart together.
    mutating func resetTrack(to first: BreadcrumbPoint?) {
        points = first.map { [$0] } ?? []
        smoothed = points
        distanceMeters = 0
        smoothedDistanceMeters = 0
        tail = nil
        stillSince = nil
    }

    /// Track points plus the live tail, for `AutoPause` (walks and runs).
    var autoPauseSamples: [AutoPause.Sample] {
        var samples = points.map { AutoPause.Sample(t: $0.t, point: $0.geo) }
        if let tail, tail.t > (points.last?.t ?? -1) {
            samples.append(AutoPause.Sample(t: tail.t, point: tail.geo))
        }
        return samples
    }

    /// The path to draw: smoothed when it is in lockstep with the raw track, else raw.
    var drawnPath: [BreadcrumbPoint] {
        smoothed.count == points.count ? smoothed : points
    }

    /// Adds one GPS fix to the track. Returns false if it was skipped (closer than `minSpacing` meters to the last point).
    /// The raw fix is stored as before (plus its accuracy); `smoothed` gets the Kalman estimate at the same index.
    /// The live distance matches the saved distance: no distance is credited across a pause.
    @discardableResult
    mutating func appendFix(latitude: Double, longitude: Double, rawSpeed: Double, at time: Date,
                            minSpacing: Double = 20,
                            accuracy: Double? = nil,
                            smoothedPoint: GeoPoint? = nil) -> Bool {
        let t = max(0, time.timeIntervalSince(startedAt))
        let geo = GeoPoint(latitude: latitude, longitude: longitude)
        if smoothed.count != points.count { smoothed = points }
        let smooth = smoothedPoint ?? geo
        let speedForStill = BreadcrumbPoint.validSpeed(rawSpeed)
        let acc = accuracy.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let incoming = BreadcrumbPoint(lat: latitude, lon: longitude, t: t, speed: speedForStill, acc: acc)
        stillSince = ArrivalTail.updatedStillSince(previous: stillSince, point: incoming,
                                                   prior: tail ?? points.last)
        tail = incoming
        if let last = points.last {
            let moved = last.geo.distance(to: geo)
            guard moved >= minSpacing else { return false }
            let spansPause = pauses.contains { $0.start >= last.t && $0.start < t }
            if !spansPause {
                distanceMeters += moved
                if let lastSmooth = smoothed.last { smoothedDistanceMeters += lastSmooth.geo.distance(to: smooth) }
            }
        }
        let speed = speedForStill
        points.append(BreadcrumbPoint(lat: latitude, lon: longitude, t: t, speed: speed, acc: acc))
        smoothed.append(BreadcrumbPoint(lat: smooth.latitude, lon: smooth.longitude, t: t, speed: speed, acc: acc))
        return true
    }
}
