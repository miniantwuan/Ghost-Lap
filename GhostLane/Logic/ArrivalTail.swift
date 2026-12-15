import Foundation

/// Where an auto-stopped session should end. Pure Foundation so Linux tests can drive it.
///
/// Auto-stop (Dec 2026): the run ends when a good (≤30 m) fix inside the arrival area
/// (`DrivePolicy.arrivalRadius`, min of the geofence and 100 m) confirms the arrival. The saved
/// arrival is the moment the path crossed into that area, interpolated between the last fix
/// outside and the first fix inside (`ArrivalCrossingTracker`), so every run is timed at the same
/// line and not at whichever fix happened to land past it (`crossingFinish`). The 45 s settle
/// below is no longer the trigger; `decision` and `arrivalOffset` remain only for the overdue-cap
/// backstop in `runGuard`.
///
/// Earlier rule (kept for the backstop):
/// After `DrivePolicy.hasArrived` is true (the car is in the tight arrival zone and the
/// run would save), keep recording until the car has been stationary for `settleSeconds`.
/// Trailing GPS jitter around the parked position is dropped; the End flag sits on the
/// first still point — where the car actually stopped — or on the last moving breadcrumb
/// when a parked car stores no further points (drive spacing is 20 m).
///
/// 0c1ca14 settled a clean stop on wall-clock time from the last stored point. aada5fe
/// required a still breadcrumb after the last moving one, so a normal brake-and-park
/// (last stored speed still above `stopSpeed`, no new points) never settled. This
/// restores the wall-clock path, still ignores low-speed GPS wander, and can also
/// judge a live fix (`tail`) that was not stored.
enum ArrivalTail {
    /// Doppler or implied speed (m/s, about 3.4 mph) at or above which the car is still moving.
    static let stopSpeed: Double = 1.5
    /// How long the car must stay in one place (seconds) before we treat it as parked.
    /// Long enough to ride out a short light inside the arrival circle; a long red may still
    /// finish early, which is better than cutting the path at the geofence.
    static let settleSeconds: TimeInterval = 45
    /// Points within this many meters of the previous fix, with no usable speed, still count
    /// as parked (GPS wander). Used only when a breadcrumb has no Doppler speed.
    static let jitterMeters: Double = 15

    enum Decision: Equatable {
        /// Still moving, or only just stopped: keep recording.
        case wait
        /// Finish at `arrivalOffset` (seconds from session start). `endIndex` is the last
        /// breadcrumb to keep (inclusive); later jitter is not part of the run.
        case finish(arrivalOffset: TimeInterval, endIndex: Int)
    }

    /// A point is moving when its Doppler speed is at least `stopSpeed`. With no speed
    /// (older tracks, synthetic points) the speed is implied from distance / dt, and a
    /// zero-dt jump larger than `jitterMeters` also counts as moving.
    /// When the fix has no Doppler and its accuracy is at least the jump distance,
    /// the implied motion is ignored: a no-Doppler GPS jump must not reset stillSince
    /// and delay auto-stop. Points with no accuracy keep the implied-speed rule so
    /// older tracks and tests stay unchanged.
    static func isMoving(_ point: BreadcrumbPoint, previous: BreadcrumbPoint?) -> Bool {
        if let speed = point.speed {
            return speed >= stopSpeed
        }
        guard let previous else { return false }
        let dt = point.t - previous.t
        let meters = point.geo.distance(to: previous.geo)
        if let acc = point.acc, acc.isFinite, acc >= 0, acc >= meters {
            return false
        }
        if dt > 0 { return meters / dt >= stopSpeed }
        return meters > jitterMeters
    }

    /// First accepted still fix (`speed < stopSpeed`), or `nil` after any moving fix.
    /// Production tracks this on `ActiveDriveState` from live tails, not only stored breadcrumbs (F5).
    static func updatedStillSince(previous: TimeInterval?, point: BreadcrumbPoint,
                                  prior: BreadcrumbPoint?) -> TimeInterval? {
        if isMoving(point, previous: prior) { return nil }
        return previous ?? point.t
    }

    /// Decide whether the arrival-zone tail has settled, and where the run should end.
    /// - Parameter nowOffset: seconds from session start to "now" (wall clock, so a parked
    ///   car that stops sending fixes can still settle, including on a run-guard tick).
    /// - Parameter live: the newest accepted fix (`ActiveDriveState.tail`), even one closer
    ///   than the breadcrumb spacing. A still-moving live fix keeps the session running.
    /// - Parameter stillSince: when the car first went still (`updatedStillSince`). The 45 s
    ///   clock starts at `max(lastMoving.t, stillSince)`, not at the last stored braking
    ///   breadcrumb, so a 37–44 s red light after a stop does not end the run (F5).
    static func decision(points: [BreadcrumbPoint], nowOffset: TimeInterval,
                         live: BreadcrumbPoint? = nil,
                         stillSince: TimeInterval? = nil) -> Decision {
        guard !points.isEmpty else { return .wait }
        // A recent live fix that is still moving means the car has not parked. A stale
        // moving tail (no fixes since the last stored braking point) must not block F1.
        if let live, isMoving(live, previous: points.last),
           nowOffset - live.t < settleSeconds {
            return .wait
        }

        var lastMoving = -1
        for i in points.indices {
            let prev = i > 0 ? points[i - 1] : nil
            if isMoving(points[i], previous: prev) { lastMoving = i }
        }
        let firstStill = lastMoving + 1
        if firstStill < points.count {
            let stoppedAt = points[firstStill].t
            guard nowOffset - stoppedAt >= settleSeconds else { return .wait }
            return .finish(arrivalOffset: stoppedAt, endIndex: firstStill)
        }
        // Last stored point is still moving — the usual case with 20 m drive spacing, because
        // the last breadcrumb while braking is above stopSpeed and a parked car stores nothing
        // more. The clock starts when the car actually stopped (F5), falling back to that last
        // moving breadcrumb when there is no still observation (F1 quiet GPS / guard tick).
        let last = points.count - 1
        let lastMovingT = points[last].t
        let clockStart = settleClockStart(lastMovingT: lastMovingT, live: live,
                                          stillSince: stillSince, previous: points[last])
        guard nowOffset - clockStart >= settleSeconds else { return .wait }
        // Saved arrival is the time the car stopped (stillSince) when known, else the last
        // moving breadcrumb — never the latest parked fix (F2).
        let arrival = stillSince.map { max(lastMovingT, $0) } ?? lastMovingT
        return .finish(arrivalOffset: arrival, endIndex: last)
    }

    /// When the 45 s settle clock starts if the last stored breadcrumb is still moving.
    static func settleClockStart(lastMovingT: TimeInterval, live: BreadcrumbPoint?,
                                 stillSince: TimeInterval?, previous: BreadcrumbPoint) -> TimeInterval {
        if let stillSince {
            return max(lastMovingT, stillSince)
        }
        if let live, !isMoving(live, previous: previous) {
            // No tracked stillSince: a still live fix means the stop was after lastMoving.
            // Use live.t so a single snapshot (the F5 test) does not treat a 41 s light as 45 s.
            // Production always passes stillSince from the first still fix so the clock does
            // not restart on every new tail.
            return max(lastMovingT, live.t)
        }
        return lastMovingT
    }

    /// Arrival time to save when the overdue cap fires: the settled stop if known, otherwise
    /// the last moving fix (or the last point), never "now" / the latest parked fix (F2).
    static func arrivalOffset(points: [BreadcrumbPoint], nowOffset: TimeInterval,
                              live: BreadcrumbPoint? = nil,
                              stillSince: TimeInterval? = nil) -> TimeInterval {
        switch decision(points: points, nowOffset: nowOffset, live: live, stillSince: stillSince) {
        case .finish(let offset, _):
            return offset
        case .wait:
            // Prefer stillSince (when the car actually stopped) over the last stored
            // braking breadcrumb, so a cap-ended run does not save a few seconds early.
            if let stillSince { return stillSince }
            var lastMoving: TimeInterval?
            for i in points.indices {
                let prev = i > 0 ? points[i - 1] : nil
                if isMoving(points[i], previous: prev) { lastMoving = points[i].t }
            }
            if let lastMoving { return lastMoving }
            if let live, !isMoving(live, previous: points.last) { return live.t }
            return points.last?.t ?? nowOffset
        }
    }

    /// Auto-stop at the arrival crossing: finish at `crossingOffset` (the good fix inside the arrival
    /// area), keeping stored breadcrumbs up to that time. Waits only when the crossing time is not
    /// finite or negative.
    static func crossingFinish(points: [BreadcrumbPoint], crossingOffset: TimeInterval) -> Decision {
        guard crossingOffset.isFinite, crossingOffset >= 0 else { return .wait }
        let endIndex = points.lastIndex { $0.t <= crossingOffset } ?? (points.count - 1)
        return .finish(arrivalOffset: crossingOffset, endIndex: endIndex)
    }

    /// A route drive brought back from its saved snapshot after Ghost Lap was closed (R5-L1, Dec 2026). If the
    /// stored track already reached the destination, finish it there instead of treating the time the app was
    /// closed as a tracking gap or an absence, which threw away or paused a run that had really arrived.
    ///
    /// The run counts as arrived when a stored point inside the arrival area (`DrivePolicy.arrivalRadius`) would
    /// have saved it (`DrivePolicy.completion` of the track up to that point is `.complete`, the same rule as the
    /// live auto-stop) AND the last stored point is still at the destination (within `endTolerance`), so a single
    /// GPS jump into the area followed by more driving does not end the run early. The first such point decides,
    /// and the arrival is the interpolated crossing into the area, as for a live auto-stop. Unlike the live check,
    /// a poor-accuracy point may decide here, because the car staying at the destination confirms it (the same
    /// trust the overdue backstop in `DrivePolicy.runningVerdict` gives a parked car).
    /// Returns nil when the track did not arrive. `endIndex` is the last breadcrumb to keep.
    static func restoredFinish(points: [BreadcrumbPoint], route: RouteGeometry, policy: DrivePolicy,
                               typicalDuration: TimeInterval?) -> (arrivalOffset: TimeInterval, endIndex: Int,
                                                                   point: GeoPoint)? {
        guard points.count >= 2, let last = points.last,
              route.end.distance(to: last.geo) <= policy.endTolerance(route: route) else { return nil }
        let radius = policy.arrivalRadius(route: route)
        // Offsets become dates on an arbitrary base for the crossing tracker; only differences matter.
        let base = Date(timeIntervalSinceReferenceDate: 0)
        var crossing = ArrivalCrossingTracker()
        for (index, point) in points.enumerated() {
            let time = base.addingTimeInterval(point.t)
            crossing.observe(point: point.geo, time: time, center: route.end, radius: radius)
            guard route.end.distance(to: point.geo) <= radius else { continue }
            let track = Array(points.prefix(index + 1))
            guard policy.completion(duration: point.t, points: track, route: route,
                                    typicalDuration: typicalDuration) == .complete else { continue }
            let entry = crossing.arrival(decidingPoint: point.geo, decidingTime: time, notBefore: base)
            let offset = max(0, entry.time.timeIntervalSince(base))
            guard case .finish(let arrivalOffset, let endIndex) = crossingFinish(points: points,
                                                                                crossingOffset: offset) else { return nil }
            return (arrivalOffset, endIndex, entry.point)
        }
        return nil
    }

    /// The recorded path up to and including the stop, with trailing jitter removed.
    static func trimmed(_ points: [BreadcrumbPoint], endIndex: Int) -> [BreadcrumbPoint] {
        guard endIndex >= 0, endIndex < points.count else { return points }
        return Array(points.prefix(endIndex + 1))
    }
}

/// Where and when the path crossed into the arrival area, so an auto-stop is timed at the line itself.
///
/// GPS fixes come about once a second, 13 to 30 m apart at road speed, so "the first fix inside" lands a
/// different distance past the line on every run. Feed every accepted fix of a drive, oldest first: the
/// tracker keeps the last fix outside the area and, when the next fix is inside, the interpolated entry
/// point and time (`CrossingInterpolator.circleEntry`). Going back outside (GPS jitter, a drive past the
/// destination) forgets the entry, so the saved arrival is always the latest crossing into the area.
/// Pure Foundation so the Linux logic tests can drive it.
struct ArrivalCrossingTracker: Equatable {
    struct Crossing: Equatable {
        var point: GeoPoint
        var time: Date
    }

    /// The newest fix outside the arrival area.
    private(set) var lastOutside: Crossing?
    /// The crossing into the area since that fix, or nil while outside.
    private(set) var entry: Crossing?

    init() {}

    /// Feed one accepted fix (oldest first).
    mutating func observe(point: GeoPoint, time: Date, center: GeoPoint, radius: Double) {
        if point.distance(to: center) > max(0, radius) {
            lastOutside = Crossing(point: point, time: time)
            entry = nil
            return
        }
        // Already inside since the last crossing: the crossing stays where it was.
        guard entry == nil else { return }
        if let outside = lastOutside, time > outside.time,
           let hit = CrossingInterpolator.circleEntry(from: (point: outside.point, time: outside.time),
                                                      to: (point: point, time: time),
                                                      center: center, radius: radius) {
            entry = Crossing(point: hit.point, time: hit.time)
        } else {
            // No fix outside the area yet (the run began inside it): this fix is the best we have.
            entry = Crossing(point: point, time: time)
        }
    }

    /// The arrival for an auto-stop decided by the fix at `point` and `time` (inside the area): the crossing
    /// into the area when one was seen between `notBefore` (the run's start) and that fix, else the fix itself.
    func arrival(decidingPoint point: GeoPoint, decidingTime time: Date, notBefore: Date) -> Crossing {
        guard let entry, entry.time <= time, entry.time >= notBefore else {
            return Crossing(point: point, time: time)
        }
        return entry
    }

    /// Forget everything (a run started or ended).
    mutating func reset() {
        lastOutside = nil
        entry = nil
    }
}
