import Foundation
import SwiftData

extension GhostLaneSchemaV1 {
    /// A named stretch between two pins, compared across any drive whose track passes both
    /// (within about 40 m, start then end, in order). Additive V1 model — see docs/checkpoints-1.md
    /// for the store-migration risk.
    @Model
    final class SavedSegment {
        var id: UUID = UUID()
        var name: String = "Segment 1"
        var startLatitude: Double = 0
        var startLongitude: Double = 0
        var endLatitude: Double = 0
        var endLongitude: Double = 0
        var createdAt: Date = Date()
        /// Route this was first created on, if any. Optional, default nil, so older stores migrate.
        var sourceRouteID: UUID? = nil

        init(name: String, start: GeoPoint, end: GeoPoint, sourceRouteID: UUID? = nil) {
            self.id = UUID()
            self.name = name
            self.startLatitude = start.latitude
            self.startLongitude = start.longitude
            self.endLatitude = end.latitude
            self.endLongitude = end.longitude
            self.createdAt = Date()
            self.sourceRouteID = sourceRouteID
        }

        var start: GeoPoint {
            get { GeoPoint(latitude: startLatitude, longitude: startLongitude) }
            set { startLatitude = newValue.latitude; startLongitude = newValue.longitude }
        }

        var end: GeoPoint {
            get { GeoPoint(latitude: endLatitude, longitude: endLongitude) }
            set { endLatitude = newValue.latitude; endLongitude = newValue.longitude }
        }
    }
}

typealias SavedSegment = GhostLaneCurrentSchema.SavedSegment
