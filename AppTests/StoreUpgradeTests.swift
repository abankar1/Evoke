import Foundation
import ReminderCore
import SwiftData
import Testing
@testable import Nudge

/// The store as it stood before timers gained `isQuick`, which is what's on a phone that had an earlier build.
enum EarlierSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [ReminderItem.self, CategoryItem.self, TimerItem.self, OccurrenceRecord.self]
    }

    @Model
    final class ReminderItem {
        var uuid = UUID()
        var title = ""
        var isDone = false
        var categoryID: UUID?
        var specData = Data()

        init(spec: ReminderSpec) {
            uuid = spec.id
            title = spec.title
            specData = SpecCoding.encode(spec)
        }
    }

    @Model
    final class CategoryItem {
        var uuid = UUID()
        var sortOrder = 0
        var specData = Data()

        init() {}
    }

    @Model
    final class TimerItem {
        var uuid = UUID()
        var specData = Data()
        var runData = Data()

        init() {}
    }

    @Model
    final class OccurrenceRecord {
        var reminderID = UUID()
        var occurrenceKey = ""
        var stateData = Data()

        init() {}
    }
}

@MainActor
struct StoreUpgradeTests {
    private func makeEarlierStore(at url: URL, reminder: ReminderSpec) throws {
        let schema = Schema(versionedSchema: EarlierSchema.self)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: configuration)
        container.mainContext.insert(EarlierSchema.ReminderItem(spec: reminder))
        try container.mainContext.save()
    }

    @Test func aStoreFromAnEarlierBuildOpensWithItsDataIntact() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "default.store")
        let reminder = ReminderSpec(title: "Bins")
        try makeEarlierStore(at: url, reminder: reminder)

        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: ReminderMigrationPlan.self, configurations: configuration)
        let store = ReminderStore(context: container.mainContext)
        #expect(store.reminders().map(\.title) == ["Bins"])
    }
}
