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
    /// (the app cannot track in the background, so an old snapshot means the run has a hole in it).
    var lastFixAt: Date?
    /// Stretches where the app was away (locked or another app in front). A run with any pause cannot become the ghost.
    var pauses: [DrivePause]
    /// When the scene last went to true `.background` during this drive. Nil if the app was on
    /// screen (active or inactive). Optional so older snapshots still decode. Used on relaunch so a
    /// stale GPS timestamp is not mistaken for the app having been away.
    var backgroundedAt: Date?
    /// Manual Start was tapped outside the start circle: the official clock and track have not begun.
    /// Optional so older snapshots still decode (false). Waiting is not a pause and not away time.
    var waitingForStart: Bool

    init(routeID: UUID, routeName: String, startedAt: Date, autoStarted: Bool,
         points: [BreadcrumbPoint] = [], distanceMeters: Double = 0,
         lastFixAt: Date? = nil, pauses: [DrivePause] = [], backgroundedAt: Date? = nil,
         waitingForStart: Bool = false) {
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
    }

    private enum CodingKeys: String, CodingKey {
        case routeID, routeName, startedAt, autoStarted, points, distanceMeters, lastFixAt, pauses, backgroundedAt, waitingForStart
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
    }

    /// Adds one GPS fix to the track. Returns false if it was skipped (closer than `minSpacing` meters to the last point).
    /// The live distance matches the saved distance: no distance is credited across a pause.
    @discardableResult
    mutating func appendFix(latitude: Double, longitude: Double, rawSpeed: Double, at time: Date,
                            minSpacing: Double = 20) -> Bool {
        let t = max(0, time.timeIntervalSince(startedAt))
        let geo = GeoPoint(latitude: latitude, longitude: longitude)
        if let last = points.last {
            let moved = last.geo.distance(to: geo)
            guard moved >= minSpacing else { return false }
            let spansPause = pauses.contains { $0.start >= last.t && $0.start < t }
            if !spansPause { distanceMeters += moved }
        }
        points.append(BreadcrumbPoint(lat: latitude, lon: longitude, t: t, speed: BreadcrumbPoint.validSpeed(rawSpeed)))
        return true
    }
}
