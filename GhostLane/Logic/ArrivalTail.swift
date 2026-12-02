import Foundation

/// Where an auto-stopped session should end: at the last real stop, not at the destination
/// geofence entry (~250 m earlier). Pure Foundation so Linux tests can drive it.
///
/// After `DrivePolicy.hasArrived` is true (the car is within the destination *save*
/// tolerance and the run would save), keep recording until the car has been stationary
/// for `settleSeconds`. Trailing GPS jitter around the parked position is dropped; the
/// End flag sits on the first point of that still cluster — where the car actually stopped.
///
/// 0c1ca14 introduced this 45 s settle so auto-stop would not fire at the 250 m geofence
/// (Anthony had seen start/stop fire about half a mile off). Its first still-cluster used
/// only `jitterMeters` around the last point and ignored `stopSpeed`, so GPS wander of
/// more than 15 m while parked reset the settle clock and the session never ended. The
/// decision now treats a point as moving when its Doppler (or implied) speed is at least
/// `stopSpeed`; low-speed wander no longer blocks the finish.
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
    ///   car that stops sending fixes can still settle).
    static func decision(points: [BreadcrumbPoint], nowOffset: TimeInterval) -> Decision {
        guard !points.isEmpty else { return .wait }
        var lastMoving = -1
        for i in points.indices {
            let prev = i > 0 ? points[i - 1] : nil
            if isMoving(points[i], previous: prev) { lastMoving = i }
        }
        let firstStill = lastMoving + 1
        guard firstStill < points.count else { return .wait }
        let stoppedAt = points[firstStill].t
        guard nowOffset - stoppedAt >= settleSeconds else { return .wait }
        return .finish(arrivalOffset: stoppedAt, endIndex: firstStill)
    }

    /// The recorded path up to and including the stop, with trailing jitter removed.
    static func trimmed(_ points: [BreadcrumbPoint], endIndex: Int) -> [BreadcrumbPoint] {
        guard endIndex >= 0, endIndex < points.count else { return points }
        return Array(points.prefix(endIndex + 1))
    }
}
