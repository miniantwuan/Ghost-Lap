import Foundation
import SwiftData

extension GhostLaneSchemaV6 {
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
        /// Track mode (V6): JSON `TrackLayout` (start/finish line, up to 3 sector lines). `nil` = not a track,
        /// which is what every route from before V6 migrates to.
        var trackData: Data? = nil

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
        /// The track layout, or nil when this route is not a track.
        var trackLayout: TrackLayout? {
            get { TrackLayout.decode(trackData) }
            set { trackData = newValue?.encoded() }
        }

        /// A kart/car track. A Walk/Run lap line reuses `trackData` with `isTrackCircuit == false`,
        /// so those routes stay in Walk/Run history and never appear as tracks.
        var isTrack: Bool { trackLayout?.isCircuit == true }

        /// Optional Walk/Run lap line (start/finish only, no sector lines). Nil for tracks and plain routes.
        var walkLapLayout: TrackLayout? {
            get {
                guard let layout = trackLayout, !layout.isCircuit else { return nil }
                return layout
            }
            set {
                if let line = newValue?.startFinish {
                    trackLayout = TrackLayout(startFinish: line, sectors: [], isTrackCircuit: false)
                } else if trackLayout?.isCircuit == false {
                    trackLayout = nil
                }
            }
        }

        /// Inferred app mode(s) for this route (`RouteOwnership`; no stored mode, no schema change).
        func isVisible(in mode: AppMode) -> Bool {
            RouteOwnership.isVisible(isTrack: isTrack, activityRaws: drives.map(\.activityRaw), in: mode,
                                     isWalkLap: walkLapLayout != nil)
        }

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

/// The app's `SavedRoute` is the one in the CURRENT schema version (see GhostLaneSchema.swift).
typealias SavedRoute = GhostLaneCurrentSchema.SavedRoute
