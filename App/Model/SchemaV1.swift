import Foundation
import ReminderCore
import SwiftData

/// The first version of the store. Specs are kept as JSON so the engine's types stay free of SwiftData, with the
/// fields worth querying copied out. It stays CloudKit-ready: nothing is unique and every field has a default.
enum SchemaV1: VersionedSchema {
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
            self.spec = spec
        }

        var spec: ReminderSpec {
            get { Self.decodeSpec(specData, id: uuid, title: title) }
            set {
                uuid = newValue.id
                title = newValue.title
                isDone = newValue.isCompleted
                categoryID = newValue.categoryID
                specData = SpecCoding.encode(newValue)
            }
        }

        /// The spec in `data`, or a bare one if it can't be read. Safe off the main thread.
        nonisolated static func decodeSpec(_ data: Data, id: UUID, title: String) -> ReminderSpec {
            SpecCoding.decode(data) ?? ReminderSpec(id: id, title: title)
        }
    }

    @Model
    final class CategoryItem {
        var uuid = UUID()
        var sortOrder = 0
        var specData = Data()

        init(spec: CategorySpec) {
            self.spec = spec
        }

        var spec: CategorySpec {
            get { Self.decodeSpec(specData, id: uuid) }
            set {
                uuid = newValue.id
                sortOrder = newValue.sortOrder
                specData = SpecCoding.encode(newValue)
            }
        }

        /// The spec in `data`, or a plain one if it can't be read. Safe off the main thread.
        nonisolated static func decodeSpec(_ data: Data, id: UUID) -> CategorySpec {
            SpecCoding.decode(data)
                ?? CategorySpec(id: id, name: "Category", colorHex: CategoryStyle.defaultColor, symbolName: CategoryStyle.defaultSymbol)
        }
    }

    @Model
    final class TimerItem {
        var uuid = UUID()
        var specData = Data()
        var runData = Data()
        /// Started from the quick controls rather than saved, so it goes away when it stops.
        var isQuick = false
        /// Whether this run rings through AlarmKit. If not, the planner schedules its notifications.
        var runUsesAlarms = false

        init(spec: TimerSpec, run: TimerRunState = .idle) {
            self.spec = spec
            self.run = run
        }

        var spec: TimerSpec {
            get { SpecCoding.decode(specData) ?? TimerSpec(id: uuid, title: "Timer", kind: .countdown(duration: 60)) }
            set {
                uuid = newValue.id
                specData = SpecCoding.encode(newValue)
            }
        }

        var run: TimerRunState {
            get { SpecCoding.decode(runData) ?? .idle }
            set { runData = SpecCoding.encode(newValue) }
        }
    }

    @Model
    final class OccurrenceRecord {
        var reminderID = UUID()
        var occurrenceKey = ""
        var stateData = Data()

        init(state: OccurrenceState) {
            self.state = state
        }

        var state: OccurrenceState {
            get { Self.decodeState(stateData, reminderID: reminderID) }
            set {
                reminderID = newValue.reminderID
                occurrenceKey = newValue.occurrence.description
                stateData = SpecCoding.encode(newValue)
            }
        }

        /// The state in `data`, or an empty one if it can't be read. Safe off the main thread.
        nonisolated static func decodeState(_ data: Data, reminderID: UUID) -> OccurrenceState {
            SpecCoding.decode(data)
                ?? OccurrenceState(reminderID: reminderID, occurrence: LocalDateTime(year: 2000, month: 1, day: 1))
        }
    }
}

typealias ReminderItem = SchemaV1.ReminderItem
typealias CategoryItem = SchemaV1.CategoryItem
typealias TimerItem = SchemaV1.TimerItem
typealias OccurrenceRecord = SchemaV1.OccurrenceRecord

enum ReminderMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum SpecCoding {
    static func encode(_ value: some Encodable) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func decode<Value: Decodable>(_ data: Data) -> Value? {
        try? JSONDecoder().decode(Value.self, from: data)
    }
}
