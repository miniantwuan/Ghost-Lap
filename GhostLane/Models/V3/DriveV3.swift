import Foundation
import SwiftData


/// Frozen snapshot of this `@Model` as shipped at `88d0ef6` (schema V3, versionIdentifier 3.0.0).
/// Do not edit. Every stored property, type, default, attribute and relationship must stay identical
/// to that commit, so a later V4 lightweight migration can still open a V3 store. Live types are on `GhostLaneSchemaV4`.

extension GhostLaneSchemaV3 {
    /// One timed run of a route.
    @Model
    final class Drive {
        var id: UUID = UUID()
        var departure: Date = Date()
        var arrival: Date = Date()
        /// Seconds between departure and arrival.
        var duration: Double = 0
        /// Calendar weekday of the departure (1 = Sunday ... 7 = Saturday).
        var weekday: Int = 1
        var distanceMeters: Double = 0
        var wasAutoStarted: Bool = false
        /// JSON-encoded `[BreadcrumbPoint]`.
        @Attribute(.externalStorage)
        var breadcrumbData: Data = Data()
        var route: SavedRoute?
        /// False for a run that was paused (app away). It still counts as a drive but can never be the ghost.
        var ghostEligible: Bool = true
        /// True when the driver stopped away from the destination and chose "Save anyway". (Default value, so older stores migrate.)
        var savedAnyway: Bool = false
        /// User override of automatic eligibility. `nil` = automatic (default, so older stores migrate),
        /// `true` = Count this run, `false` = Don't count this run.
        var countOverride: Bool? = nil
        /// Shared identifier for drives that took the same branch off the usual path.
        /// `nil` (default, so older stores migrate untouched) means this run stayed on the usual path.
        var alternateGroupId: UUID? = nil
        /// Distance along the usual path, in meters, of the last on-path point before this branch.
        /// `nil` when this run is not an alternate.
        var splitMeters: Double? = nil
        /// Distance along the usual path, in meters, of the first point back on the path (or the end B).
        /// `nil` when this run is not an alternate.
        var rejoinMeters: Double? = nil

        init(departure: Date,
             arrival: Date,
             breadcrumbs: [BreadcrumbPoint],
             distanceMeters: Double,
             wasAutoStarted: Bool,
             route: SavedRoute?,
             ghostEligible: Bool = true,
             savedAnyway: Bool = false,
             countOverride: Bool? = nil) {
            self.id = UUID()
            self.departure = departure
            self.arrival = arrival
            self.duration = arrival.timeIntervalSince(departure)
            self.weekday = Calendar.current.component(.weekday, from: departure)
            self.distanceMeters = distanceMeters
            self.wasAutoStarted = wasAutoStarted
            self.breadcrumbData = Breadcrumbs.encode(breadcrumbs)
            self.route = route
            self.ghostEligible = ghostEligible
            self.savedAnyway = savedAnyway
            self.countOverride = countOverride
        }

        var notCountedReason: NotCountedReason? {
            NotCountedReason.of(ghostEligible: ghostEligible, savedAnyway: savedAnyway, override: countOverride)
        }

        var record: DriveRecord {
            DriveRecord(id: id, departure: departure, duration: duration, ghostEligible: ghostEligible)
        }

        var breadcrumbs: [BreadcrumbPoint] {
            Breadcrumbs.decode(breadcrumbData)
        }

        /// Whether this run is a branch off the usual path (and must not become the route's ghost).
        var isAlternate: Bool {
            alternateGroupId != nil
        }
    }
}
