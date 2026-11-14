import Foundation
import SwiftData

extension GhostLaneSchemaV6 {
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
        /// How this run was done: `ActivityMode` raw value. `nil` (default, so V4 stores migrate untouched)
        /// and any unknown value mean `.drive`. Ghosts, bests and every aggregate compare only runs of the same mode.
        var activityRaw: String? = nil
        /// Track mode (V6): this session's laps, JSON `[Lap]`, computed when it was saved so later edits to the
        /// track never rewrite history. `nil` for every other run and for every run from before V6.
        var lapData: Data? = nil

        init(departure: Date,
             arrival: Date,
             breadcrumbs: [BreadcrumbPoint],
             distanceMeters: Double,
             wasAutoStarted: Bool,
             route: SavedRoute?,
             ghostEligible: Bool = true,
             savedAnyway: Bool = false,
             countOverride: Bool? = nil,
             activityRaw: String? = nil) {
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
            self.activityRaw = activityRaw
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

        /// This run's mode (`nil` or unknown raw value = drive).
        var activity: ActivityMode {
            ActivityMode(raw: activityRaw)
        }

        /// The shared ghost/best/aggregate predicate (`ActivityMode.countsTowardGhost`) for this run against `mode`.
        /// Track mode: the counted laps (no out-lap or in-lap). Empty for other modes.
        var laps: [Lap] {
            Lap.decode(lapData)
        }

        func countsTowardGhost(in mode: ActivityMode) -> Bool {
            ActivityMode.countsTowardGhost(eligible: ghostEligible, groupId: alternateGroupId,
                                           activityRaw: activityRaw, mode: mode)
        }
    }
}

/// The app's `Drive` is the one in the CURRENT schema version (see GhostLaneSchema.swift).
typealias Drive = GhostLaneCurrentSchema.Drive

/// Lets `ModeFiltering` pick ghosts, bests and stats per mode (all members already exist on `Drive`).
extension GhostLaneSchemaV6.Drive: ModeRun {}
