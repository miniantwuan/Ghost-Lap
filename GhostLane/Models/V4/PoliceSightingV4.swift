import Foundation
import SwiftData


/// Frozen snapshot of this `@Model` as shipped at `870043b` (schema V4, versionIdentifier 4.0.0).
/// Do not edit. Every stored property, type, default, attribute and relationship must stay identical
/// to that commit, so the V5 lightweight migration can still open a V4 store. Live types are on `GhostLaneSchemaV5`.

extension GhostLaneSchemaV4 {
    /// A user-placed map marker. The entity name stays `PoliceSighting` so the V3→V4
    /// migration can be lightweight (a rename is not). Police is one tag; `tagRaw == nil`
    /// (the default, so older stores migrate) means the Police tag, and timestamps are untouched.
    @Model
    final class PoliceSighting {
        var id: UUID = UUID()
        var latitude: Double = 0
        var longitude: Double = 0
        var timestamp: Date = Date()
        /// Storage for `MarkerTag`. `nil` means Police (V3 rows migrate this way).
        var tagRaw: String? = nil
        /// Label for a custom tag. `nil` for presets and for migrated V3 rows.
        var customLabel: String? = nil
        /// Pinned markers do not fade and stay visible forever. Default `false` so older stores migrate unpinned.
        var isPinned: Bool = false

        init(location: GeoPoint, timestamp: Date = Date(),
             tag: MarkerTag = .police, isPinned: Bool = false) {
            self.id = UUID()
            self.latitude = location.latitude
            self.longitude = location.longitude
            self.timestamp = timestamp
            self.tagRaw = tag.storageRaw
            self.customLabel = MarkerTag.resolve(tagRaw: tag.storageRaw, customLabel: tag.customLabel).customLabel
            self.isPinned = isPinned
        }

        var location: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }

        /// The Swift API for this row: a tagged map marker. The store entity is still `PoliceSighting`.
        var markerTag: MarkerTag {
            get { MarkerTag.resolve(tagRaw: tagRaw, customLabel: customLabel) }
            set {
                let resolved = MarkerTag.resolve(tagRaw: newValue.storageRaw, customLabel: newValue.customLabel)
                tagRaw = resolved.storageRaw
                customLabel = resolved.customLabel
            }
        }

        var record: SightingRecord {
            SightingRecord(id: id, location: location, timestamp: timestamp,
                           tag: markerTag, isPinned: isPinned)
        }
    }
}
