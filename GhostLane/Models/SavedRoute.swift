import Foundation
import SwiftData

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

    var start: GeoPoint {
        get { GeoPoint(latitude: startLatitude, longitude: startLongitude) }
        set { startLatitude = newValue.latitude; startLongitude = newValue.longitude }
    }

    var end: GeoPoint {
        get { GeoPoint(latitude: endLatitude, longitude: endLongitude) }
        set { endLatitude = newValue.latitude; endLongitude = newValue.longitude }
    }

    var records: [DriveRecord] { drives.map { $0.record } }
    var stats: RouteStats? { RouteStats(drives: records) }
}
