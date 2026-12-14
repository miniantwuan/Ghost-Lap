import Foundation

/// Backup for geofence start detection while the app is open: watches GPS fixes and reports the moment a
/// position goes from inside a route's start circle to outside it. Pure logic so it can be unit tested.
///
/// It only reacts to a real inside-to-outside move seen while the app is open. Opening the app already
/// outside the circle never starts a drive, and opening it inside never does either: `observe` needs
/// two consecutive good (≤30 m), fresh fixes beyond r+75 m after an exit edge.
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
    /// A start needs real movement out of the circle: confirming fixes must be at least this far
    /// beyond the start radius (r+75 m), so opening the app at home leaves time to switch routes.
    static let startConfirmMeters: Double = 75
    /// Consecutive good, fresh fixes beyond r+75 that confirm a start (GPS backup and region exit).
    static let requiredConfirmingFixes = 2
    /// A fix older than this (seconds, against the wall clock) never decides a start, so a cached
    /// CoreLocation fix delivered at launch cannot look like a move out of the circle.
    static let maxStartFixAge: TimeInterval = 5
    /// After a start-region exit, how long the detector waits for confirming fixes. When it runs out,
    /// the exit is dropped. It NEVER starts on timeout: a launch-time or noisy exit at home with weak
    /// GPS caused the TestFlight false start (the old 20 s "start anyway" garage fallback).
    static let regionExitConfirmWindow: TimeInterval = 300

    private var inside: [UUID: Bool] = [:]
    private var cooldownUntil: Date?
    /// After `noteAutoStop`, each route must see a good inside fix before its next exit can start a drive.
    private var needsRearm = false
    private var rearmed: Set<UUID> = []
    /// Consecutive confirming fixes beyond r+75 per route, after an exit edge (GPS or region).
    private var confirmations: [UUID: Int] = [:]
    /// Routes whose start circle the GPS backup saw left (beyond r+25 after a good inside fix);
    /// they wait for confirming fixes beyond r+75.
    private var leftByGPS: Set<UUID> = []
    /// Start-region exits waiting for confirming fixes, with when each one lapses.
    private var regionExits: [UUID: Date] = [:]
    /// Fixes timestamped before this (the app opening or tracking restarting) never decide a start.
    private var notBefore: Date?
    /// The last good inside fix per route, so a quick start can tell a real departure from a GPS jump.
    private var lastInsideFix: [UUID: (point: GeoPoint, time: Date)] = [:]
    /// Fastest believable move from the last inside fix to a quick-start fix (about 155 mph).
    static let quickStartMaxSpeed: Double = 70
    /// Allowance for two fixes' GPS error (2 × `maxDecisionAccuracy`).
    static let quickStartSlackMeters: Double = 60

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
            lastInsideFix[routeID] = (position, now)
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

    /// The app was opened (cold launch or back from the background): only fixes from now on may
    /// decide a start, and "inside" must be seen again with a fresh good fix. Inside state, exit edges
    /// and region exits from before are dropped, so a phone that was last seen at home and is opened
    /// elsewhere (or a cached fix at launch) cannot look like a move out of the circle. The cooldown
    /// and re-arm after a session are kept.
    mutating func noteLaunch(at now: Date) {
        notBefore = now
        inside = [:]
        confirmations = [:]
        leftByGPS = []
        regionExits = [:]
        lastInsideFix = [:]
    }

    /// The move from the last good inside fix to `position` is one a vehicle could make in the time
    /// between them. A single GPS jump from home to far outside fails, and then the usual r+75 m
    /// confirming fixes decide instead.
    func isBelievableDeparture(routeID: UUID, to position: GeoPoint, at now: Date) -> Bool {
        guard let last = lastInsideFix[routeID] else { return false }
        let seconds = max(0, now.timeIntervalSince(last.time))
        return last.point.distance(to: position) <= Self.quickStartMaxSpeed * seconds + Self.quickStartSlackMeters
    }

    /// Good accuracy (≤30 m), timestamped after `noteLaunch`, and at most `maxStartFixAge` old.
    func isFreshDecisionFix(accuracy: Double, timestamp: Date, now: Date) -> Bool {
        guard Self.isDecisionAccuracy(accuracy) else { return false }
        if let notBefore, timestamp < notBefore { return false }
        let age = now.timeIntervalSince(timestamp)
        return age <= Self.maxStartFixAge && age >= -Self.maxStartFixAge
    }

    /// Production auto-start (GPS backup and region exit). Feed every fix while the app is open.
    /// Returns true once, when this route should start now.
    ///
    /// A start needs, in order: an exit edge (a good inside fix then a good fix beyond r+25, or an
    /// iOS start-region exit), then `requiredConfirmingFixes` consecutive good, fresh fixes beyond
    /// r+75. Opening the app inside the circle can never start a drive: poor, cached or launch-time
    /// fixes are ignored, and a fix back inside r+75 resets the count.
    ///
    /// - Parameter quickStart: this is the route picked on the Drive screen, with the app open. Then the first good,
    ///   fresh fix past the start line (r+25 m after a good inside fix) starts it at once, with no r+75 m confirming
    ///   fixes: the driver chose this route, so waiting for 100 more meters only delays the drive screen. The
    ///   cooldown and re-arm after a stop still apply, a single GPS jump from inside to far out is not believed
    ///   (`isBelievableDeparture`; the r+75 m fixes decide then), and the false-start guards still cancel a run
    ///   that never gets far.
    mutating func observe(routeID: UUID, route: RouteGeometry, position: GeoPoint,
                          accuracy: Double, timestamp: Date, now: Date, quickStart: Bool = false) -> Bool {
        guard isFreshDecisionFix(accuracy: accuracy, timestamp: timestamp, now: now) else { return false }
        if let lapse = regionExits[routeID], now >= lapse {
            regionExits[routeID] = nil
        }
        // Still home: a good, fresh fix within r+25 cancels a pending region exit (a noisy or
        // launch-time exit must not leave a window open for two stray fixes far out). A real
        // departure still starts: this fix sets "inside" when it is within r, and the GPS edge
        // path takes over once the car is past r+25.
        if regionExits[routeID] != nil, route.start.distance(to: position) <= route.radius + hysteresisMeters {
            regionExits[routeID] = nil
            confirmations[routeID] = 0
        }
        if update(routeID: routeID, route: route, position: position, now: now, accuracy: accuracy) {
            leftByGPS.insert(routeID)
        }
        let d = route.start.distance(to: position)
        if quickStart, leftByGPS.contains(routeID), d > route.radius + hysteresisMeters,
           isBelievableDeparture(routeID: routeID, to: position, at: now),
           allowsAutoStart(routeID: routeID, at: now) {
            confirmations[routeID] = 0
            leftByGPS.remove(routeID)
            regionExits[routeID] = nil
            inside[routeID] = false
            return true
        }
        let pending = leftByGPS.contains(routeID) || regionExits[routeID] != nil
        guard pending, d > route.radius + Self.startConfirmMeters else {
            confirmations[routeID] = 0
            if d <= route.radius { leftByGPS.remove(routeID) }
            return false
        }
        let viaGPS = leftByGPS.contains(routeID)
        let allowed = viaGPS || allowsRegionExitStart(routeID: routeID, at: now)
        guard allowed else {
            confirmations[routeID] = 0
            return false
        }
        let count = (confirmations[routeID] ?? 0) + 1
        confirmations[routeID] = count
        guard count >= Self.requiredConfirmingFixes else { return false }
        confirmations[routeID] = 0
        leftByGPS.remove(routeID)
        regionExits[routeID] = nil
        inside[routeID] = false
        return true
    }

    /// An iOS start-region exit (app open). It never starts a drive by itself: it only opens a
    /// `regionExitConfirmWindow` in which `observe` may start on confirming fixes beyond r+75
    /// (the garage case: GPS was too weak inside, the first good fixes are already well outside).
    mutating func noteRegionExit(routeID: UUID, at now: Date) {
        guard allowsRegionExitStart(routeID: routeID, at: now) else { return }
        regionExits[routeID] = now.addingTimeInterval(Self.regionExitConfirmWindow)
        confirmations[routeID] = 0
    }

    /// True while a region exit is waiting for confirming fixes.
    func hasPendingRegionExit(routeID: UUID, at now: Date) -> Bool {
        guard let lapse = regionExits[routeID] else { return false }
        return now < lapse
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
        confirmations = [:]
        leftByGPS = []
        regionExits = [:]
        lastInsideFix = [:]
    }

    /// A drive for this route began some other way (manual Start, geofence exit). Mark the start circle as already left,
    /// so the first fix at the destination afterwards cannot look like "just left the start".
    mutating func markStarted(routeID: UUID) {
        inside[routeID] = false
        confirmations[routeID] = 0
        leftByGPS.remove(routeID)
        regionExits[routeID] = nil
    }

    /// Forget what we knew (call when routes change or tracking restarts). The post-stop cooldown is kept: saving
    /// or editing a route right after Stop (which rebuilds the geofences and calls this) must not let the very next
    /// fix restart a drive. The cooldown is a fixed 3 minutes, so keeping it cannot block a start for long.
    mutating func reset() {
        inside = [:]
        needsRearm = false
        rearmed = []
        confirmations = [:]
        leftByGPS = []
        regionExits = [:]
        lastInsideFix = [:]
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
