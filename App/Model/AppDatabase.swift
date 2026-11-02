import Foundation
import SwiftData

enum AppDatabase {
    /// In the App Group so the extensions can read it, or the app's own container if the build wasn't signed with
    /// one. The default file protection stays, since intents run while the phone is locked. CloudKit is off
    /// explicitly: SwiftData would otherwise try to use it.
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let group: ModelConfiguration.GroupContainer = AppGroup.containerURL == nil ? .none : .identifier(AppGroup.identifier)
        let configuration = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: schema, groupContainer: group, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: ReminderMigrationPlan.self, configurations: configuration)
    }
}
