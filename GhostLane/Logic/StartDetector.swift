import Foundation

/// Backup for geofence start detection while the app is open: watches GPS fixes and reports the moment a
/// position goes from inside a route's start circle to outside it. Pure logic so it can be unit tested.
///
/// It only reacts to a real inside-to-outside move seen while the app is open. Opening the app already
/// outside the circle never starts a drive.
///
/// After an auto-stop, `noteAutoStop` starts a cooldown and requires a good-accuracy re-arm
/// (a fix inside the start circle) before another auto-start can fire, so one 90 m GPS jump
/// at a reverse-route start cannot begin a new session (F4). Geometry of `update(routeID:route:position:)`
/// is unchanged when no auto-stop has been noted, so existing tests keep their r+25 m hysteresis.
struct StartDetector {
    /// Extra meters beyond the radius before a position counts as "outside" (GPS jitter guard).
    var hysteresisMeters: Double = 25
    /// Routes whose start is farther than this from the driver are not "armed" (the screen may sleep).
    var armedDistanceMeters: Double = 3000
    /// Horizontal accuracy (meters) at or under which a fix may decide auto-start or auto-stop.
    /// Tighter than the 100 m `lastLocation` marker rule; slightly looser than `StartPathGate.maxAccuracy`
    /// (20 m) so a tree-covered start can still fire, but a 90 m jump cannot (F3 / F4).
    static let maxDecisionAccuracy: Double = 30
    /// Seconds after an auto-stop before a new auto-start may fire.
    static let cooldownSeconds: TimeInterval = 180
    /// After a start-region exit with no recent ≤30 m fix, wait this long for a confirming
    /// good-accuracy fix beyond r+25 (the path backfill still starts at first motion).
    /// If none arrives, start anyway so a garage start is not blocked (F6).
    static let regionExitConfirmTimeout: TimeInterval = 20

    private var inside: [UUID: Bool] = [:]
    private var cooldownUntil: Date?
    /// After `noteAutoStop`, each route must see a good inside fix before its next exit can start a drive.
    private var needsRearm = false
    private var rearmed: Set<UUID> = []

    init() {}

    static func isDecisionAccuracy(_ accuracy: Double) -> Bool {
        accuracy.isFinite && accuracy >= 0 && accuracy <= maxDecisionAccuracy
    }

    /// Feed one fix. Returns true when this route's start circle was just left.
    mutating func update(routeID: UUID, route: RouteGeometry, position: GeoPoint) -> Bool {
        update(routeID: routeID, route: route, position: position, now: Date(), accuracy: nil)
    }

    /// - Parameter accuracy: when provided, fixes worse than `maxDecisionAccuracy` are ignored
    ///   (they do not arm, re-arm, or fire). Nil keeps the geometric behavior for unit tests.
    mutating func update(routeID: UUID, route: RouteGeometry, position: GeoPoint,
                         now: Date, accuracy: Double?) -> Bool {
        if let accuracy, !Self.isDecisionAccuracy(accuracy) { return false }
        let d = route.start.distance(to: position)
        if d <= route.radius {
            inside[routeID] = true
            if needsRearm { rearmed.insert(routeID) }
            return false
        }
        if d > route.radius + hysteresisMeters, inside[routeID] == true {
            if !allowsAutoStart(routeID: routeID, at: now) {
                // Left the circle during cooldown or before re-arm: forget "inside" so we
                // do not fire later without a fresh inside fix, but do not start a drive.
                inside[routeID] = false
                return false
            }
            inside[routeID] = false
            return true
        }
        return false
    }

    /// True when a GPS-backup auto-start is allowed for this route (cooldown elapsed and,
    /// after a session end, a re-arm for this route). Region exit after the cooldown may
    /// start without re-arm; see `allowsRegionExitStart`.
    func allowsAutoStart(routeID: UUID, at now: Date = Date()) -> Bool {
        if let until = cooldownUntil, now < until { return false }
        if needsRearm, !rearmed.contains(routeID) { return false }
        return true
    }

    /// After the post-stop cooldown, an iOS start-region exit may begin a drive even if
    /// the route never got a ≤30 m inside fix (a garage start cannot re-arm from GPS
    /// alone, F6). The GPS backup still requires `allowsAutoStart`. Duplicate sessions
    /// are refused by `startDrive` (`active != nil`).
    ///
    /// Start-region `didEnter` is not enabled in production (`notifyOnEntry` stays false)
    /// so arriving home at a reverse-route start does not re-arm and open a GPS-backup
    /// start after the cooldown (F4 / F7). Garage recovery is this region-exit path.
    /// `noteRegionEntry` remains for tests and is not wired to a geofence.
    func allowsRegionExitStart(routeID: UUID, at now: Date = Date()) -> Bool {
        if let until = cooldownUntil, now < until { return false }
        return true
    }

    /// Kept for tests and a possible future start-region entry hook. Production does not
    /// set `notifyOnEntry` on start geofences (F7): an entry must never start or end a
    /// drive, and re-arming on arrival home would weaken F4.
    mutating func noteRegionEntry(routeID: UUID) {
        inside[routeID] = true
        if needsRearm { rearmed.insert(routeID) }
    }

    /// How to treat a deferred region-exit start once a new fix (or the timeout) arrives.
    enum RegionExitConfirmDecision: Equatable {
        /// Start now: a good-accuracy fix is already beyond r+25, or the timeout elapsed
        /// with only poor or missing GPS (garage fallback).
        case start
        /// A good-accuracy fix is still inside r+25: drop the pending start.
        case cancel
        /// Keep waiting for a good outside fix or the timeout.
        case wait
    }

    /// - Parameter position: current fix, if any. `nil` / non-decision accuracy waits until
    ///   `timeoutAt`, then starts (garage). A good inside fix cancels.
    func confirmDeferredRegionExit(route: RouteGeometry, now: Date, timeoutAt: Date,
                                   position: GeoPoint?, accuracy: Double?) -> RegionExitConfirmDecision {
        if let position, let accuracy, Self.isDecisionAccuracy(accuracy) {
            return isConfirmedOutside(route: route, position: position, accuracy: accuracy) ? .start : .cancel
        }
        if now >= timeoutAt { return .start }
        return .wait
    }

    /// A recent, good-accuracy fix (≤30 m) confirms a region-exit start only when it is
    /// beyond r+25 m. Used to ignore a noisy geofence exit while the driver is still
    /// inside the start circle (half-mile starts). Fixes worse than 30 m do not confirm
    /// or veto, so a garage start is not blocked after cooldown (F6).
    func isConfirmedOutside(route: RouteGeometry, position: GeoPoint, accuracy: Double) -> Bool {
        guard Self.isDecisionAccuracy(accuracy) else { return false }
        return route.start.distance(to: position) > route.radius + hysteresisMeters
    }

    /// Call when a session ends so a noisy fix at a reverse-route start cannot immediately
    /// begin a new auto drive. Requires a good inside fix and `cooldownSeconds` of quiet.
    mutating func noteAutoStop(at now: Date = Date()) {
        cooldownUntil = now.addingTimeInterval(Self.cooldownSeconds)
        needsRearm = true
        rearmed = []
        inside = [:]
    }

    /// A drive for this route began some other way (manual Start, geofence exit). Mark the start circle as already left,
    /// so the first fix at the destination afterwards cannot look like "just left the start".
    mutating func markStarted(routeID: UUID) { inside[routeID] = false }

    /// Forget what we knew (call when routes change or tracking restarts).
    mutating func reset() {
        inside = [:]
        cooldownUntil = nil
        needsRearm = false
        rearmed = []
    }

    /// True if some route start is near enough that a drive could begin soon (or there is no fix yet).
    /// Used to keep the screen awake only while waiting to start.
    func isArmed(routes: [RouteGeometry], position: GeoPoint?) -> Bool {
        guard !routes.isEmpty else { return false }
        guard let position else { return true }
        return routes.contains { $0.start.distance(to: position) <= armedDistanceMeters }
    }
}

/// When the screen may be allowed to sleep while the app is open. A drive in progress always keeps it awake.
/// While only waiting at a route start ("armed"), it stays awake only until nothing has moved for a while,
/// so a phone left open at work all day does not burn battery.
struct ScreenAwakePolicy {
    /// Seconds without movement (or opening the app) after which an armed phone may sleep. 12 minutes.
    var idleTimeoutSeconds: Double = 720

    init() {}

    func shouldKeepAwake(driveActive: Bool, armed: Bool, secondsSinceMovement: Double) -> Bool {
        if driveActive { return true }
        return armed && secondsSinceMovement < idleTimeoutSeconds
    }

    /// Seconds from now until an armed, idle phone should be allowed to sleep (0 if already past).
    func secondsUntilSleep(secondsSinceMovement: Double) -> Double {
        max(0, idleTimeoutSeconds - secondsSinceMovement)
    }
}
