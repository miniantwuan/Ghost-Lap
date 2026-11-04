import SwiftData

/// Version 1 of the stored data.
///
/// How to change a model later (a change SwiftData cannot do by itself, for example renaming or removing a property):
/// 1. FREEZE the old shapes: move the CURRENT model classes into `GhostLaneSchemaV1` as nested copies
///    (`enum GhostLaneSchemaV1 { @Model final class SavedRoute { ... } ... }`) and keep them exactly as shipped.
///    V1 must describe what is already on users' phones.
/// 2. Put the CHANGED models (the new shapes) into `GhostLaneSchemaV2`, and point the app's top-level classes at them.
/// 3. Append V2 to `GhostLaneMigrationPlan.schemas` and add a `MigrationStage` (lightweight or custom) from V1 to V2.
///
/// Adding a property WITH a default value (like `Drive.ghostEligible`) needs none of this: SwiftData migrates it automatically.
/// Today V1 points at the live top-level classes, which is correct only while no model has changed since the first release.
enum GhostLaneSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [SavedRoute.self, Drive.self, PoliceSighting.self]
    }
}

enum GhostLaneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [GhostLaneSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
