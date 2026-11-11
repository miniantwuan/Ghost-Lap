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

    /// Name used for a queued return trip. Blank names fall back to "Route" so the
    /// copy is still readable if the user saves without typing one.
    static func returnTripName(from name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Route" : trimmed
        return "\(base) (return)"
    }

    /// Draft of the reverse commute. The editor builds this on Save so Cancel does
    /// not insert a leftover route; the list context menu can insert the same draft immediately.
    static func returnTrip(name: String,
                           startLabel: String,
                           endLabel: String,
                           start: GeoPoint,
                           end: GeoPoint,
                           geofenceRadius: Double,
                           autoDetect: Bool) -> ReturnTripDraft {
        ReturnTripDraft(
            name: returnTripName(from: name),
            startLabel: endLabel,
            endLabel: startLabel,
            start: end,
            end: start,
            geofenceRadius: geofenceRadius,
            autoDetect: autoDetect
        )
    }
}

struct ReturnTripDraft: Equatable {
    var name: String
    var startLabel: String
    var endLabel: String
    var start: GeoPoint
    var end: GeoPoint
    var geofenceRadius: Double
    var autoDetect: Bool
}
