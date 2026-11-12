import Foundation
import SwiftData

/// The versioned description of the stored data (SwiftData `VersionedSchema`).
///
/// THE PATTERN (Apple's): each schema version is an enum that owns its `@Model` classes as NESTED types,
/// so the V1, V2 and V3 types are distinct snapshots. V1 lives in `Models/V1/` as `DriveV1.swift`,
/// `SavedRouteV1.swift` and `PoliceSightingV1.swift` and is a frozen copy of the models as shipped at
/// `fbd2c82`. V2 lives in `Models/V2/` as `DriveV2.swift`, `SavedRouteV2.swift`, `PoliceSightingV2.swift`
/// and `SavedSegmentV2.swift` (unique basenames, so Xcode does not collide with the live sources) and
/// is a frozen copy of the models as shipped at `63241c6`. V3 lives in `Models/Drive.swift`,
/// `SavedRoute.swift`, `PoliceSighting.swift` and `SavedSegment.swift`. The app's own names
/// (`SavedRoute`, `Drive`, `PoliceSighting`, `SavedSegment`) are `typealias`es to the classes of the
/// LATEST version, through `GhostLaneCurrentSchema`. App code never names a version.
///
/// V1 IS FROZEN at `fbd2c82`: every model, property, type, default, attribute and relationship must stay
/// exactly as that commit, because they describe the store already on Anthony's phone. `versionIdentifier`
/// is `Schema.Version(1, 0, 0)`, identical to `fbd2c82`. Do not edit a V1 class.
///
/// V2 IS FROZEN at `63241c6`: every stored property, type, default, attribute and relationship must stay
/// exactly as that commit. `versionIdentifier` is `Schema.Version(2, 0, 0)`. Do not edit a V2 class.
///
/// HOW TO CHANGE A MODEL LATER:
/// 1. Leave V1, V2 and V3 untouched. Add `enum GhostLaneSchemaV4: VersionedSchema` with copies of all
///    the models, edited to the new shapes (`extension GhostLaneSchemaV4 { @Model final class ... }`).
/// 2. Change `GhostLaneCurrentSchema` to `GhostLaneSchemaV4`. The typealiases then point at the V4 classes.
/// 3. Append V4 to `GhostLaneMigrationPlan.schemas` and add a `MigrationStage` from V3 to V4.
///    Use only lightweight-compatible changes (optional or defaulted stored properties, no renames).
///
/// V2 is a lightweight migration from V1: `Drive.countOverride` (optional, default `nil`),
/// `SavedRoute.checkpointData` (default empty `Data`), and a new `SavedSegment` model. Those are the only
/// stored-model differences from `fbd2c82`. V2 also has the matching inits and computed helpers
/// (`notCountedReason` passes the override; `SavedRoute.checkpoints` wraps `checkpointData`).
///
/// V3 is a lightweight migration from V2: three optional fields on `Drive` — `alternateGroupId`,
/// `splitMeters` and `rejoinMeters` — all defaulting to `nil`, so existing drives migrate untouched
/// and stay on the usual path. No new models, no renames, no relationship changes.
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

/// The schema version the app's models belong to. Change this (and only this) when a new version becomes the latest.
typealias GhostLaneCurrentSchema = GhostLaneSchemaV3

enum GhostLaneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [GhostLaneSchemaV1.self, GhostLaneSchemaV2.self, GhostLaneSchemaV3.self]
    }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: GhostLaneSchemaV1.self, toVersion: GhostLaneSchemaV2.self),
            .lightweight(fromVersion: GhostLaneSchemaV2.self, toVersion: GhostLaneSchemaV3.self),
        ]
    }
}
