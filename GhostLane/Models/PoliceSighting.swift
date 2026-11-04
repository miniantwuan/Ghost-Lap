import Foundation
import SwiftData

extension GhostLaneSchemaV1 {
    /// A one-tap "police seen here" report made by the user.
    @Model
    final class PoliceSighting {
        var id: UUID = UUID()
        var latitude: Double = 0
        var longitude: Double = 0
        var timestamp: Date = Date()

        init(location: GeoPoint, timestamp: Date = Date()) {
            self.id = UUID()
            self.latitude = location.latitude
            self.longitude = location.longitude
            self.timestamp = timestamp
        }

        var location: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }

        var record: SightingRecord {
            SightingRecord(id: id, location: location, timestamp: timestamp)
        }
    }
}

/// The app's `PoliceSighting` is the one in the CURRENT schema version (see GhostLaneSchema.swift).
typealias PoliceSighting = GhostLaneCurrentSchema.PoliceSighting
