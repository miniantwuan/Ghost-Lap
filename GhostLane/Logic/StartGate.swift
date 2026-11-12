import Foundation

/// When a manual Start may begin the official clock and track: already inside the start
/// circle, entering it, or passing through it between two GPS fixes. Auto-start is unchanged
/// (it already begins on leaving the circle). Pure Foundation so Linux tests can drive it.
enum StartGate {
    /// How the car met the start circle.
    enum Kind: Equatable {
        /// Already inside (or on) the circle when Start was tapped.
        case alreadyInside
        /// Crossed from outside to inside, including a pass-through between two fixes.
        case entered
        /// The segment between two outside fixes came within the circle (grazed or cut through).
        case passedThrough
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
               let hit = GeoPoint.firstIntersection(from: previous.point, to: current,
                                                    center: route.start, radius: route.radius) {
                let dt = currentTime.timeIntervalSince(previous.time)
                let time = previous.time.addingTimeInterval(max(0, dt) * hit.fraction)
                let kind: Kind = isInside(current, route: route) ? .entered : .passedThrough
                let speed = interpolatedSpeed(from: previous, to: (current, currentTime, currentSpeed), fraction: hit.fraction)
                return Event(kind: kind, time: time, point: hit.point, speed: speed)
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
