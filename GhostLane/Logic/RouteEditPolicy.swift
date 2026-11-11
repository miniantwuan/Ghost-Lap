import Foundation

/// How editing a route's start or destination treats drives that are already saved on it.
///
/// Edits write to the existing `SavedRoute` (same id). Past drives stay attached and keep the
/// `ghostEligible` / `savedAnyway` flags they were saved with; they are not recomputed against the
/// new points. If the start or destination moves a long way, old runs may no longer match the new
/// commute, but they are not deleted or unmarked.
enum RouteEditPolicy {
    /// A start or destination move larger than this (meters) is called out as significant.
    static let significantMoveMeters: Double = 500

    static func endpointsMovedSignificantly(oldStart: GeoPoint, oldEnd: GeoPoint,
                                            newStart: GeoPoint, newEnd: GeoPoint) -> Bool {
        oldStart.distance(to: newStart) > significantMoveMeters
            || oldEnd.distance(to: newEnd) > significantMoveMeters
    }

    /// Shown in the route editor when changing an existing route.
    static let historyNote = "Past drives stay on this route and keep their times. If you move the start or destination a long way, old runs may no longer match the new commute, but they are not deleted or unmarked."
}
