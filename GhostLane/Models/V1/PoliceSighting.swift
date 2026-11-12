import Foundation
import SwiftData

/// Frozen snapshot of this `@Model` as shipped at `fbd2c82` (the TestFlight build Anthony has installed).
/// Do not edit. Every stored property, type, default, attribute and relationship must stay identical
/// to that commit, so the V1 schema hash can match the store on his phone. Live types are on `GhostLaneSchemaV2`.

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
