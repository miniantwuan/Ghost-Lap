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

// MARK: - Line crossings (track mode)

extension CrossingInterpolator {
    /// Where the segment a→b crosses the finite line `line` in its FORWARD direction, with a time linear
    /// along a→b. Segment–segment intersection in a local metric plane around `line.a`; the direction is the
    /// sign of the cross product of the line vector with the movement, compared with the line's stored forward
    /// direction. A reverse crossing, a miss past either end of the line, or a segment that only touches the line
    /// from the forward side returns nil. A fix exactly on the line counts once: for the segment arriving on it.
    static func lineCrossing(from a: GeoPoint, at t0: Double,
                             to b: GeoPoint, at t1: Double,
                             line: TrackLine) -> Crossing? {
        let origin = line.a
        let l = TrackLine.project(line.b, origin: origin)
        let p = TrackLine.project(a, origin: origin)
        let q = TrackLine.project(b, origin: origin)
        let f = line.forwardVector
        func cross(_ u: (east: Double, north: Double), _ v: (east: Double, north: Double)) -> Double {
            u.east * v.north - u.north * v.east
        }
        let forwardSide = cross(l, f)
        let lengthSquared = l.east * l.east + l.north * l.north
        guard abs(forwardSide) > 1e-9, lengthSquared > 1e-6 else { return nil }
        let sign: Double = forwardSide > 0 ? 1 : -1
        // Signed side, positive on the forward side.
        let sp = cross(l, p) * sign
        let sq = cross(l, q) * sign
        guard sp < 0, sq >= 0 else { return nil }
        let fraction = sp / (sp - sq)
        let x = (east: p.east + fraction * (q.east - p.east), north: p.north + fraction * (q.north - p.north))
        let along = (x.east * l.east + x.north * l.north) / lengthSquared
        guard along >= 0, along <= 1 else { return nil }
        let point = TrackLine.unproject(x, origin: origin)
        return Crossing(point: point, fraction: fraction, time: time(at: fraction, from: t0, to: t1), distance: 0)
    }

    static func lineCrossing(from a: (point: GeoPoint, time: Date), to b: (point: GeoPoint, time: Date),
                             line: TrackLine) -> TimedCrossing? {
        lineCrossing(from: a.point, at: 0, to: b.point, at: b.time.timeIntervalSince(a.time), line: line).map {
            TimedCrossing(point: $0.point, fraction: $0.fraction, time: a.time.addingTimeInterval($0.time))
        }
    }
}
