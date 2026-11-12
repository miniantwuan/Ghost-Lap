import Foundation
import SwiftData

/// The versioned description of the stored data (SwiftData `VersionedSchema`).
///
/// THE PATTERN (Apple's): each schema version is an enum that owns its `@Model` classes as NESTED types,
/// so the V1 types are distinct snapshots from the live V2 types. V1 lives in `Models/V1/` as `DriveV1.swift`,
/// `SavedRouteV1.swift` and `PoliceSightingV1.swift` (unique basenames, so Xcode does not collide with the
/// live V2 sources) and is a frozen copy of the models as shipped at `fbd2c82`. V2 lives in `Models/Drive.swift`, `SavedRoute.swift`,
/// `PoliceSighting.swift` and `SavedSegment.swift`. The app's own names (`SavedRoute`, `Drive`,
/// `PoliceSighting`, `SavedSegment`) are `typealias`es to the classes of the LATEST version, through
/// `GhostLaneCurrentSchema`. App code never names a version.
///
/// V1 IS FROZEN at `fbd2c82`: every model, property, type, default, attribute and relationship must stay
/// exactly as that commit, because they describe the store already on Anthony's phone. `versionIdentifier`
/// is `Schema.Version(1, 0, 0)`, identical to `fbd2c82`. Do not edit a V1 class.
///
/// HOW TO CHANGE A MODEL LATER:
/// 1. Leave V1 and V2 untouched. Add `enum GhostLaneSchemaV3: VersionedSchema` with copies of all the models,
///    edited to the new shapes (`extension GhostLaneSchemaV3 { @Model final class ... }`).
/// 2. Change `GhostLaneCurrentSchema` to `GhostLaneSchemaV3`. The typealiases then point at the V3 classes.
/// 3. Append V3 to `GhostLaneMigrationPlan.schemas` and add a `MigrationStage` from V2 to V3.
///
/// V2 is a lightweight migration from V1: `Drive.countOverride` (optional, default `nil`),
/// `SavedRoute.checkpointData` (default empty `Data`), and a new `SavedSegment` model. Those are the only
/// stored-model differences from `fbd2c82`. V2 also has the matching inits and computed helpers
/// (`notCountedReason` passes the override; `SavedRoute.checkpoints` wraps `checkpointData`).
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

/// The schema version the app's models belong to. Change this (and only this) when a new version becomes the latest.
typealias GhostLaneCurrentSchema = GhostLaneSchemaV2

enum GhostLaneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [GhostLaneSchemaV1.self, GhostLaneSchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: GhostLaneSchemaV1.self, toVersion: GhostLaneSchemaV2.self)]
    }
}
