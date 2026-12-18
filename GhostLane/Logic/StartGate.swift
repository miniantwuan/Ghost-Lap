import Foundation

/// When a manual Start may begin the official clock and track. A route run (drive, walk or run from A to B)
/// starts the moment it leaves the start circle (`evaluateExit`), the same as an auto start, so every run of a
/// route is timed from the same line however long it sat inside the circle first. A Walk/Run on a lap line
/// still starts on reaching the circle (`evaluate`): a building loop never leaves it. Pure Foundation so Linux
/// tests can drive it.
enum StartGate {
    /// Meters beyond the radius the deciding fix must be before a manual start opens on leaving the circle,
    /// so GPS jitter at the edge of the circle does not start the clock (the same guard as auto start).
    static let exitHysteresisMeters: Double = 25

    /// How the car met the start circle.
    enum Kind: Equatable {
        /// Already inside (or on) the circle when Start was tapped.
        case alreadyInside
        /// Crossed from outside to inside, including a pass-through between two fixes.
        case entered
        /// The segment between two outside fixes came within the circle (grazed or cut through).
        case passedThrough
        /// Left the circle: the path went from inside it to outside it.
        case left
    }

    struct Event: Equatable {
        var kind: Kind
        var time: Date
        var point: GeoPoint
        var speed: Double?
    }

    static func isInside(_ point: GeoPoint, route: RouteGeometry) -> Bool {
        point.distance(to: route.start) <= route.radius
    }

    /// Decide whether the official run should begin, given the previous fix (if any) and the current one.
    static func evaluate(previous: (point: GeoPoint, time: Date)?,
                         current: GeoPoint,
                         currentTime: Date,
                         currentSpeed: Double? = nil,
                         route: RouteGeometry) -> Event? {
        if let previous {
            if !isInside(previous.point, route: route),
               let hit = CrossingInterpolator.circleEntry(from: previous, to: (current, currentTime),
                                                          center: route.start, radius: route.radius) {
                let kind: Kind = isInside(current, route: route) ? .entered : .passedThrough
                let speed = interpolatedSpeed(from: previous, to: (current, currentTime, currentSpeed), fraction: hit.fraction)
                return Event(kind: kind, time: hit.time, point: hit.point, speed: speed)
            }
            if isInside(current, route: route) {
                // Already inside on this fix (and no crossing was found — previous was also inside).
                return Event(kind: .alreadyInside, time: currentTime, point: current, speed: currentSpeed)
            }
            return nil
        }
        if isInside(current, route: route) {
            return Event(kind: .alreadyInside, time: currentTime, point: current, speed: currentSpeed)
        }
        return nil
    }

    /// Whether a manual Start of this kind of run waits for the car to leave the start circle (`evaluateExit`).
    /// Track sessions have no start gate, and a Walk/Run on a lap line starts on reaching the circle.
    static func opensOnExit(isTrack: Bool, onFootLapLine: Bool) -> Bool {
        !isTrack && !onFootLapLine
    }

    /// The line on the "Waiting for start point" card.
    static func waitingCaption(opensOnExit: Bool) -> String {
        opensOnExit ? "Timing starts when you leave the start circle." : "Timing starts when you reach the start."
    }

    /// Route runs: the official run begins the moment the path leaves the start circle.
    ///
    /// - Parameter lastInside: the latest fix seen inside the circle since Start was tapped (nil if none yet).
    /// - Parameter previous: the fix before `current`, for a fast pass that never had a fix inside the circle.
    /// - Returns: the exit, interpolated on the circle's edge, once `current` is beyond r + `exitHysteresisMeters`.
    ///   Nil while still inside, at the edge, or never in the circle.
    static func evaluateExit(lastInside: (point: GeoPoint, time: Date)?,
                             previous: (point: GeoPoint, time: Date)?,
                             current: GeoPoint,
                             currentTime: Date,
                             currentSpeed: Double? = nil,
                             route: RouteGeometry) -> Event? {
        let d = current.distance(to: route.start)
        guard d > route.radius + exitHysteresisMeters else { return nil }
        if let lastInside,
           let hit = CrossingInterpolator.circleExit(from: lastInside, to: (point: current, time: currentTime),
                                                     center: route.start, radius: route.radius) {
            return Event(kind: .left, time: hit.time, point: hit.point, speed: currentSpeed)
        }
        // No fix inside: a pass between two outside fixes that cut through the circle starts where it left it.
        if let previous, !isInside(previous.point, route: route),
           GeoPoint.firstIntersection(from: previous.point, to: current, center: route.start,
                                      radius: route.radius) != nil,
           let back = GeoPoint.firstIntersection(from: current, to: previous.point, center: route.start,
                                                 radius: route.radius) {
            let fraction = 1 - back.fraction
            let time = CrossingInterpolator.time(at: fraction, from: previous.time, to: currentTime)
            return Event(kind: .passedThrough, time: time, point: back.point, speed: currentSpeed)
        }
        return nil
    }

    /// Drop samples before the official start and rebase times so the first point is `t = 0`.
    /// The start point (A) is prepended if it is not already the first sample.
    static func trimToStart(points: [BreadcrumbPoint], start: BreadcrumbPoint) -> [BreadcrumbPoint] {
        var result: [BreadcrumbPoint] = []
        result.append(BreadcrumbPoint(lat: start.lat, lon: start.lon, t: 0, speed: start.speed))
        for point in points {
            if point.t + 1e-9 < start.t { continue }
            let samePlace = start.geo.distance(to: point.geo) < 1
            if samePlace && result.count == 1 { continue }
            let t = max(0, point.t - start.t)
            result.append(BreadcrumbPoint(lat: point.lat, lon: point.lon, t: t, speed: point.speed))
        }
        return result
    }

    /// Waiting for the start circle is not "away": it must not pause or cancel a run.
    static func shouldApplyAwayRules(waitingForStart: Bool) -> Bool {
        !waitingForStart
    }

    private static func interpolatedSpeed(from previous: (point: GeoPoint, time: Date),
                                          to current: (point: GeoPoint, time: Date, speed: Double?),
                                          fraction: Double) -> Double? {
        if let speed = current.speed, speed.isFinite, speed >= 0 { return speed }
        let dt = current.time.timeIntervalSince(previous.time)
        guard dt > 0 else { return current.speed }
        let dist = previous.point.distance(to: current.point)
        guard dist.isFinite, dist >= 0 else { return current.speed }
        return dist / dt
    }
}

/// The small map on the Drive screen's Ready card: where you are next to the start circle
/// before an auto start. Pure Foundation so Linux tests can drive it.
enum StartPreview {
    /// Within this distance of the start the map frames both you and the circle.
    static let frameBothWithinMeters: Double = 3_000
    /// The map never shows less than this, so a small circle still has some street around it.
    static let minimumSpanMeters: Double = 300

    struct Frame: Equatable {
        var center: GeoPoint
        /// Width and height of the shown area, in meters.
        var spanMeters: Double
    }

    enum Status: Equatable {
        case waitingForLocation
        case inside
        /// Meters from the edge of the circle.
        case outside(meters: Double)
    }

    static func frame(start: GeoPoint, radius: Double, user: GeoPoint?) -> Frame {
        let r = radius.isFinite && radius > 0 ? radius : 100
        let base = max(3 * r, minimumSpanMeters)
        guard let user else { return Frame(center: start, spanMeters: base) }
        let d = user.distance(to: start)
        guard d.isFinite, d <= frameBothWithinMeters else { return Frame(center: start, spanMeters: base) }
        let en = start.eastNorth(to: user)
        let mid = start.offset(east: en.east / 2, north: en.north / 2)
        // Half the span covers half the gap plus the circle with a little room.
        return Frame(center: mid, spanMeters: max(base, d + 3 * r))
    }

    static func status(start: GeoPoint, radius: Double, user: GeoPoint?) -> Status {
        guard let user else { return .waitingForLocation }
        let d = user.distance(to: start)
        if d <= radius { return .inside }
        return .outside(meters: d - radius)
    }

    /// One line under the map, in the app's own units.
    static func caption(_ status: Status) -> String {
        switch status {
        case .waitingForLocation:
            return "Finding your location…"
        case .inside:
            return "You're in the start circle. Timing starts the moment you leave it."
        case .outside(let meters):
            let miles = meters / RouteDistance.metersPerMile
            let distance = miles < 0.1 ? "less than 0.1 mi" : RouteDistance.milesString(meters)
            return "You're \(distance) from the start circle. Go into it, then leave it to start timing."
        }
    }
}
