import SwiftData

/// Version 1 of the stored data. When a model changes in a way SwiftData cannot migrate by itself,
/// add `GhostLaneSchemaV2` (copy the changed models into it), append it to `GhostLaneMigrationPlan.schemas`,
/// and add a stage to `stages`. Adding a property WITH a default value (like `Drive.ghostEligible`) needs no stage.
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
