import Foundation

/// The one place crossing times are computed: start and finish circles, checkpoints, segment
/// ends, and alternate-route split/rejoin pins. Given the two fixes on either side of the line
/// or point, it finds the crossing point on the straight segment between them and gives it a time
/// linear in the fraction along that segment, instead of using the first fix past it.
/// Pure Foundation; times are seconds (`Double`) or `Date`.
enum CrossingInterpolator {
    struct Crossing: Equatable {
        var point: GeoPoint
        /// 0 at the first fix, 1 at the second.
        var fraction: Double
        /// Interpolated time, in the same units as the inputs.
        var time: Double
        /// Distance from the crossing point to the pin (closest approach), or 0 for a circle edge.
        var distance: Double
    }

    struct TimedCrossing: Equatable {
        var point: GeoPoint
        var fraction: Double
        var time: Date
    }

    /// Linear time at `fraction` between `t0` and `t1` (a backwards pair counts as zero duration).
    static func time(at fraction: Double, from t0: Double, to t1: Double) -> Double {
        t0 + min(1, max(0, fraction)) * max(0, t1 - t0)
    }

    static func time(at fraction: Double, from t0: Date, to t1: Date) -> Date {
        t0.addingTimeInterval(time(at: fraction, from: 0, to: t1.timeIntervalSince(t0)))
    }

    /// Closest approach of the segment a→b to `pin` (checkpoints, segment ends, splits).
    static func closestApproach(from a: GeoPoint, at t0: Double,
                                to b: GeoPoint, at t1: Double,
                                pin: GeoPoint) -> Crossing {
        let hit = GeoPoint.closestPoint(onSegmentFrom: a, to: b, target: pin)
        return Crossing(point: hit.point, fraction: hit.fraction,
                        time: time(at: hit.fraction, from: t0, to: t1), distance: hit.distance)
    }

    /// Where a→b first enters the circle, when `a` is outside it. Nil if `a` is inside or the
    /// segment misses the circle.
    static func circleEntry(from a: GeoPoint, at t0: Double,
                            to b: GeoPoint, at t1: Double,
                            center: GeoPoint, radius: Double) -> Crossing? {
        guard a.distance(to: center) > max(0, radius),
              let hit = GeoPoint.firstIntersection(from: a, to: b, center: center, radius: radius) else { return nil }
        return Crossing(point: hit.point, fraction: hit.fraction,
                        time: time(at: hit.fraction, from: t0, to: t1), distance: 0)
    }

    /// Where a→b leaves the circle, when `a` is inside and `b` is outside. Nil otherwise.
    static func circleExit(from a: GeoPoint, at t0: Double,
                           to b: GeoPoint, at t1: Double,
                           center: GeoPoint, radius: Double) -> Crossing? {
        let r = max(0, radius)
        guard a.distance(to: center) <= r, b.distance(to: center) > r,
              let back = GeoPoint.firstIntersection(from: b, to: a, center: center, radius: r) else { return nil }
        let fraction = 1 - back.fraction
        return Crossing(point: back.point, fraction: fraction,
                        time: time(at: fraction, from: t0, to: t1), distance: 0)
    }

    static func circleEntry(from a: (point: GeoPoint, time: Date), to b: (point: GeoPoint, time: Date),
                            center: GeoPoint, radius: Double) -> TimedCrossing? {
        circleEntry(from: a.point, at: 0, to: b.point, at: b.time.timeIntervalSince(a.time),
                    center: center, radius: radius).map {
            TimedCrossing(point: $0.point, fraction: $0.fraction, time: a.time.addingTimeInterval($0.time))
        }
    }

    static func circleExit(from a: (point: GeoPoint, time: Date), to b: (point: GeoPoint, time: Date),
                           center: GeoPoint, radius: Double) -> TimedCrossing? {
        circleExit(from: a.point, at: 0, to: b.point, at: b.time.timeIntervalSince(a.time),
                   center: center, radius: radius).map {
            TimedCrossing(point: $0.point, fraction: $0.fraction, time: a.time.addingTimeInterval($0.time))
        }
    }

    /// Latest entry into the circle along consecutive fixes (oldest first), e.g. the finish.
    static func lastCircleEntry(along fixes: [(point: GeoPoint, time: Date)],
                                center: GeoPoint, radius: Double) -> TimedCrossing? {
        guard fixes.count >= 2 else { return nil }
        var found: TimedCrossing?
        for i in 1..<fixes.count {
            if let hit = circleEntry(from: fixes[i - 1], to: fixes[i], center: center, radius: radius) {
                found = hit
            }
        }
        return found
    }

    /// First exit from the circle along consecutive fixes (oldest first), e.g. an auto-start.
    static func firstCircleExit(along fixes: [(point: GeoPoint, time: Date)],
                                center: GeoPoint, radius: Double) -> TimedCrossing? {
        guard fixes.count >= 2 else { return nil }
        for i in 1..<fixes.count {
            if let hit = circleExit(from: fixes[i - 1], to: fixes[i], center: center, radius: radius) {
                return hit
            }
        }
        return nil
    }
}
