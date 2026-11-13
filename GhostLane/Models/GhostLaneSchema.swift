import Foundation
import SwiftData

/// The versioned description of the stored data (SwiftData `VersionedSchema`).
///
/// THE PATTERN (Apple's): each schema version is an enum that owns its `@Model` classes as NESTED types,
/// so the V1–V4 types are distinct snapshots. V1 lives in `Models/V1/` and is frozen at `fbd2c82`.
/// V2 lives in `Models/V2/` and is frozen at `63241c6`. V3 lives in `Models/V3/` as `DriveV3.swift`,
/// `SavedRouteV3.swift`, `PoliceSightingV3.swift` and `SavedSegmentV3.swift` (unique basenames) and is
/// a frozen copy of the models as shipped at `88d0ef6`. V4 lives in `Models/Drive.swift`,
/// `SavedRoute.swift`, `PoliceSighting.swift` and `SavedSegment.swift`. The app's own names
/// (`SavedRoute`, `Drive`, `PoliceSighting`, `SavedSegment`) are `typealias`es to the classes of the
/// LATEST version, through `GhostLaneCurrentSchema`. App code never names a version.
///
/// V1 IS FROZEN at `fbd2c82`. V2 IS FROZEN at `63241c6`. V3 IS FROZEN at `88d0ef6`: every stored
/// property, type, default, attribute and relationship must stay exactly as that commit.
/// `versionIdentifier` is `Schema.Version(3, 0, 0)`. Do not edit a V3 class.
///
/// HOW TO CHANGE A MODEL LATER:
/// 1. Leave V1–V4 untouched. Add `enum GhostLaneSchemaV5: VersionedSchema` with copies of all
///    the models, edited to the new shapes (`extension GhostLaneSchemaV5 { @Model final class ... }`).
/// 2. Change `GhostLaneCurrentSchema` to `GhostLaneSchemaV5`. The typealiases then point at the V5 classes.
/// 3. Append V5 to `GhostLaneMigrationPlan.schemas` and add a `MigrationStage` from V4 to V5.
///    Use only lightweight-compatible changes (optional or defaulted stored properties, no renames).
///
/// V2 is a lightweight migration from V1: `Drive.countOverride` (optional, default `nil`),
/// `SavedRoute.checkpointData` (default empty `Data`), and a new `SavedSegment` model.
///
/// V3 is a lightweight migration from V2: three optional fields on `Drive` — `alternateGroupId`,
/// `splitMeters` and `rejoinMeters` — all defaulting to `nil`.
///
/// V4 is a lightweight migration from V3. The `PoliceSighting` entity name is kept (renaming is
/// not lightweight). Three fields are added: `tagRaw: String? = nil` (nil means the Police tag,
/// so existing rows map to Police with their timestamps untouched), `customLabel: String? = nil`,
/// and `isPinned: Bool = false`. No new models, no renames, no relationship changes. Marker
/// records stay on this phone.
enum GhostLaneSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [GhostLaneSchemaV1.SavedRoute.self, GhostLaneSchemaV1.Drive.self, GhostLaneSchemaV1.PoliceSighting.self]
    }
}

enum GhostLaneSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        [GhostLaneSchemaV2.SavedRoute.self, GhostLaneSchemaV2.Drive.self,
         GhostLaneSchemaV2.PoliceSighting.self, GhostLaneSchemaV2.SavedSegment.self]
    }
}

enum GhostLaneSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        [GhostLaneSchemaV3.SavedRoute.self, GhostLaneSchemaV3.Drive.self,
         GhostLaneSchemaV3.PoliceSighting.self, GhostLaneSchemaV3.SavedSegment.self]
    }
}

enum GhostLaneSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] {
        [GhostLaneSchemaV4.SavedRoute.self, GhostLaneSchemaV4.Drive.self,
         GhostLaneSchemaV4.PoliceSighting.self, GhostLaneSchemaV4.SavedSegment.self]
    }
}

/// The schema version the app's models belong to. Change this (and only this) when a new version becomes the latest.
typealias GhostLaneCurrentSchema = GhostLaneSchemaV4

enum GhostLaneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [GhostLaneSchemaV1.self, GhostLaneSchemaV2.self, GhostLaneSchemaV3.self, GhostLaneSchemaV4.self]
    }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: GhostLaneSchemaV1.self, toVersion: GhostLaneSchemaV2.self),
            .lightweight(fromVersion: GhostLaneSchemaV2.self, toVersion: GhostLaneSchemaV3.self),
            .lightweight(fromVersion: GhostLaneSchemaV3.self, toVersion: GhostLaneSchemaV4.self),
        ]
    }
}
