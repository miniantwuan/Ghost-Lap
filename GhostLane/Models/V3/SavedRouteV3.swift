import Foundation
import SwiftData


/// Frozen snapshot of this `@Model` as shipped at `88d0ef6` (schema V3, versionIdentifier 3.0.0).
/// Do not edit. Every stored property, type, default, attribute and relationship must stay identical
/// to that commit, so a later V4 lightweight migration can still open a V3 store. Live types are on `GhostLaneSchemaV4`.

extension GhostLaneSchemaV3 {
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

        /// Drives that stayed on the usual path (including runs that are not counted).
        var usualPathDrives: [Drive] {
            drives.filter { $0.alternateGroupId == nil }
        }

        /// The ghost: the quickest counted run on the usual path. Alternates never become the ghost.
        var ghostDrive: Drive? {
            usualPathDrives.filter {
                AlternateRoutes.countsTowardGhost(eligible: $0.ghostEligible, groupId: $0.alternateGroupId)
            }.min(by: { $0.duration < $1.duration })
        }

        /// Clean usual-path runs only (paused runs and alternates are excluded): used for predictions,
        /// typical time, average, ghost, worst, so they all agree and a faster alternate cannot
        /// replace the main route's ghost.
        var records: [DriveRecord] { DriveRecord.countable(usualPathDrives.map { $0.record }) }
        var stats: RouteStats? { RouteStats(drives: usualPathDrives.map { $0.record }) }
    }
}
