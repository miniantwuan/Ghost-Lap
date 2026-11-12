import SwiftData

/// The versioned description of the stored data (SwiftData `VersionedSchema`).
///
/// THE PATTERN (Apple's): each schema version is an enum that owns its `@Model` classes as NESTED types
/// (`Models/SavedRoute.swift`, `Drive.swift`, `PoliceSighting.swift` and `SavedSegment.swift` declare them in `extension GhostLaneSchemaV1`). The
/// app's own names (`SavedRoute`, `Drive`, `PoliceSighting`, `SavedSegment`) are `typealias`es to the classes of the LATEST version, through
/// `GhostLaneCurrentSchema`. So the app code never names a version.
///
/// V1 IS FROZEN: its classes must stay exactly as shipped, because they describe what is already on users' phones.
/// (Nothing has been released yet, so today V1 is also the live version.) Do not edit a V1 class after release.
///
/// HOW TO CHANGE A MODEL LATER (a change SwiftData cannot do by itself, such as renaming or removing a property, or changing a type):
/// 1. Leave V1 untouched. Add `enum GhostLaneSchemaV2: VersionedSchema` with COPIES of all the models, edited to the new shapes
///    (new files `extension GhostLaneSchemaV2 { @Model final class ... }`).
/// 2. Change `GhostLaneCurrentSchema` to `GhostLaneSchemaV2`. The typealiases then point at the V2 classes.
/// 3. Append V2 to `GhostLaneMigrationPlan.schemas` and add a `MigrationStage` (lightweight or custom) from V1 to V2.
///
/// Adding a property WITH a default value is a lightweight change SwiftData handles when the store opens without a
/// migration plan, but it STILL changes the model shape. Once V1 has shipped, even that should be a new version, so the
/// plan can describe it (the migration stages are what keep old data safe). Unverified on a device: see docs/phase2-group-c.md.
enum GhostLaneSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [SavedRoute.self, Drive.self, PoliceSighting.self, SavedSegment.self]
    }
}

/// The schema version the app's models belong to. Change this (and only this) when a new version becomes the latest.
typealias GhostLaneCurrentSchema = GhostLaneSchemaV1

enum GhostLaneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [GhostLaneSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
