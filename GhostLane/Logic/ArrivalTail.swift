import Foundation

/// Where an auto-stopped session should end: at the last real stop, not at the destination
/// geofence entry (~250 m earlier). Pure Foundation so Linux tests can drive it.
///
/// After `DrivePolicy.hasArrived` is true (the car is inside the destination circle and the
/// run would save), keep recording until the car has been stationary for `settleSeconds`.
/// Trailing GPS jitter around the parked position is dropped; the End flag sits on the first
/// point of that still cluster — where the car actually stopped.
enum ArrivalTail {
    /// Doppler or implied speed (m/s, about 3.4 mph) at or above which the car is still moving.
    static let stopSpeed: Double = 1.5
    /// How long the car must stay in one place (seconds) before we treat it as parked.
    /// Long enough to ride out a short light inside the arrival circle; a long red may still
    /// finish early, which is better than cutting the path at the geofence.
    static let settleSeconds: TimeInterval = 45
    /// Points within this many meters of the last fix belong to the parked cluster (GPS wander).
    static let jitterMeters: Double = 15

    enum Decision: Equatable {
        /// Still moving, or only just stopped: keep recording.
        case wait
        /// Finish at `arrivalOffset` (seconds from session start). `endIndex` is the last
        /// breadcrumb to keep (inclusive); later jitter is not part of the run.
        case finish(arrivalOffset: TimeInterval, endIndex: Int)
    }

    /// Decide whether the arrival-zone tail has settled, and where the run should end.
    /// - Parameter nowOffset: seconds from session start to "now" (wall clock, so a parked
    ///   car that stops sending fixes can still settle).
    static func decision(points: [BreadcrumbPoint], nowOffset: TimeInterval) -> Decision {
        guard !points.isEmpty else { return .wait }
        let last = points.count - 1
        var firstStill = last
        let parkedAt = points[last].geo
        while firstStill > 0, points[firstStill - 1].geo.distance(to: parkedAt) <= jitterMeters {
            firstStill -= 1
        }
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
