import Foundation

/// Where an auto-stopped session should end: at the last real stop, not at the destination
/// geofence entry (~250 m earlier). Pure Foundation so Linux tests can drive it.
///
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
    static func isMoving(_ point: BreadcrumbPoint, previous: BreadcrumbPoint?) -> Bool {
        if let speed = point.speed {
            return speed >= stopSpeed
        }
        guard let previous else { return false }
        let dt = point.t - previous.t
        let meters = point.geo.distance(to: previous.geo)
        if dt > 0 { return meters / dt >= stopSpeed }
        return meters > jitterMeters
    }

    /// Decide whether the arrival-zone tail has settled, and where the run should end.
    /// - Parameter nowOffset: seconds from session start to "now" (wall clock, so a parked
    ///   car that stops sending fixes can still settle, including on a run-guard tick).
    /// - Parameter live: the newest accepted fix (`ActiveDriveState.tail`), even one closer
    ///   than the breadcrumb spacing. A still-moving live fix keeps the session running.
    static func decision(points: [BreadcrumbPoint], nowOffset: TimeInterval,
                         live: BreadcrumbPoint? = nil) -> Decision {
        guard !points.isEmpty else { return .wait }
        // A live fix that is still moving means the car has not parked, even if breadcrumbs are quiet.
        if let live, isMoving(live, previous: points.last) { return .wait }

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
        // more. Settle on wall-clock time from that last moving fix (0c1ca14 / F1).
        let last = points.count - 1
        let stoppedAt = points[last].t
        guard nowOffset - stoppedAt >= settleSeconds else { return .wait }
        return .finish(arrivalOffset: stoppedAt, endIndex: last)
    }

    /// Arrival time to save when the overdue cap fires: the settled stop if known, otherwise
    /// the last moving fix (or the last point), never "now" / the latest parked fix (F2).
    static func arrivalOffset(points: [BreadcrumbPoint], nowOffset: TimeInterval,
                              live: BreadcrumbPoint? = nil) -> TimeInterval {
        switch decision(points: points, nowOffset: nowOffset, live: live) {
        case .finish(let offset, _):
            return offset
        case .wait:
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

    /// The recorded path up to and including the stop, with trailing jitter removed.
    static func trimmed(_ points: [BreadcrumbPoint], endIndex: Int) -> [BreadcrumbPoint] {
        guard endIndex >= 0, endIndex < points.count else { return points }
        return Array(points.prefix(endIndex + 1))
    }
}
