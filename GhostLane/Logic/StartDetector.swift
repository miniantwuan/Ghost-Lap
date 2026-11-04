import Foundation

/// Backup for geofence start detection while the app is open: watches GPS fixes and reports the moment a
/// position goes from inside a route's start circle to outside it. Pure logic so it can be unit tested.
///
/// It only reacts to a real inside-to-outside move seen while the app is open. Opening the app already
/// outside the circle never starts a drive.
struct StartDetector {
    /// Extra meters beyond the radius before a position counts as "outside" (GPS jitter guard).
    var hysteresisMeters: Double = 25
    /// Routes whose start is farther than this from the driver are not "armed" (the screen may sleep).
    var armedDistanceMeters: Double = 3000

    private var inside: [UUID: Bool] = [:]

    init() {}

    /// Feed one fix. Returns true when this route's start circle was just left.
    mutating func update(routeID: UUID, route: RouteGeometry, position: GeoPoint) -> Bool {
        let d = route.start.distance(to: position)
        if d <= route.radius {
            inside[routeID] = true
            return false
        }
        if d > route.radius + hysteresisMeters, inside[routeID] == true {
            inside[routeID] = false
            return true
        }
        return false
    }

    /// A drive for this route began some other way (manual Start, geofence exit). Mark the start circle as already left,
    /// so the first fix at the destination afterwards cannot look like "just left the start".
    mutating func markStarted(routeID: UUID) { inside[routeID] = false }

    /// Forget what we knew (call when routes change or tracking restarts).
    mutating func reset() { inside = [:] }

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
