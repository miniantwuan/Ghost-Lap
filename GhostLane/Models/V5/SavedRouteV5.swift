import Foundation
import SwiftData


/// Frozen snapshot of this `@Model` as shipped at `dc3d407` (schema V5, versionIdentifier 5.0.0).
/// Do not edit. Every stored property, type, default, attribute and relationship must stay identical
/// to that commit, so the V6 lightweight migration can still open a V5 store. Live types are on `GhostLaneSchemaV6`.

extension GhostLaneSchemaV5 {
    /// A route the user drives repeatedly (e.g. home -> work).
    @Model
    final class SavedRoute {
        var id: UUID = UUID()
        var name: String = ""
        var startLabel: String = ""
        var endLabel: String = ""
        var startLatitude: Double = 0
        var startLongitude: Double = 0
        var endLatitude: Double = 0
        var endLongitude: Double = 0
        /// Radius (meters) of the start/end geofences.
        var geofenceRadius: Double = 250
        /// Auto-detect drive start (leaving start geofence) and end (arriving at destination).
        var autoDetect: Bool = true
        var createdAt: Date = Date()
        /// Route-editor checkpoints (JSON `[CheckpointPin]`). Default empty, so older stores migrate.
        var checkpointData: Data = Data()

        @Relationship(deleteRule: .cascade, inverse: \Drive.route)
        var drives: [Drive] = []

        init(name: String,
             startLabel: String = "",
             endLabel: String = "",
             start: GeoPoint,
             end: GeoPoint,
             geofenceRadius: Double = 250,
             autoDetect: Bool = true) {
            self.id = UUID()
            self.name = name
            self.startLabel = startLabel
            self.endLabel = endLabel
            self.startLatitude = start.latitude
            self.startLongitude = start.longitude
            self.endLatitude = end.latitude
            self.endLongitude = end.longitude
            self.geofenceRadius = geofenceRadius
            self.autoDetect = autoDetect
            self.createdAt = Date()
        }

        var checkpoints: [CheckpointPin] {
            get { CheckpointList.decode(checkpointData) }
            set { checkpointData = CheckpointList.encode(newValue) }
        }

        var start: GeoPoint {
            get { GeoPoint(latitude: startLatitude, longitude: startLongitude) }
            set { startLatitude = newValue.latitude; startLongitude = newValue.longitude }
        }

        var end: GeoPoint {
            get { GeoPoint(latitude: endLatitude, longitude: endLongitude) }
            set { endLatitude = newValue.latitude; endLongitude = newValue.longitude }
        }

        /// Start, end and (clamped) circle radius for the drive rules in `Logic/DrivePolicy.swift`.
        var geometry: RouteGeometry {
            RouteGeometry(start: start, end: end, radius: max(geofenceRadius, 100))
        }

        /// Runs of one mode (walks never mix with drives). The route itself is shared by every mode.
        /// All of these go through `ModeFiltering` (Logic/ActivityMode.swift), which is unit tested.
        func drives(for mode: ActivityMode) -> [Drive] {
            ModeFiltering.runs(drives, mode: mode)
        }

        /// Runs of `mode` that stayed on the usual path (including runs that are not counted).
        func usualPathDrives(for mode: ActivityMode) -> [Drive] {
            ModeFiltering.usualPath(drives, mode: mode)
        }

        /// The ghost for `mode`: the quickest counted usual-path run of that mode. Alternates never become the ghost.
        func ghostDrive(for mode: ActivityMode) -> Drive? {
            ModeFiltering.ghost(drives, mode: mode)
        }

        /// Clean usual-path runs of `mode` only (paused runs, alternates and other modes are excluded): used for
        /// predictions, typical time, average, ghost, worst, so they all agree and a faster alternate (or a drive,
        /// for a walk) cannot replace the ghost.
        func records(for mode: ActivityMode) -> [DriveRecord] {
            ModeFiltering.records(drives, mode: mode)
        }

        func stats(for mode: ActivityMode) -> RouteStats? {
            ModeFiltering.stats(drives, mode: mode)
        }
    }
}
