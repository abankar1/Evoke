import Foundation
import Observation
import ReminderCore
import SwiftData

/// Every change to reminders and categories goes through here, from the app's screens and from intents, so
/// `onChange` sees them all.
@MainActor @Observable
final class ReminderStore {
    @ObservationIgnored let context: ModelContext
    /// Runs after each change, for anything that follows the data (the alert schedule).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Goes up with every change, so a screen can tell its copy is out of date without reading the data itself.
    private(set) var revision = 0

    init(context: ModelContext) {
        self.context = context
    }

    var calendar: Calendar { Calendar.reminders() }

    // MARK: Reading

    func reminders() -> [ReminderSpec] {
        items().map(\.spec)
    }

    func reminder(id: UUID) -> ReminderSpec? {
        item(id: id)?.spec
    }

    func occurrenceStates() -> [OccurrenceState] {
        ((try? context.fetch(FetchDescriptor<OccurrenceRecord>())) ?? []).map(\.state)
    }

    func categories() -> [CategorySpec] {
        let sorted = FetchDescriptor<CategoryItem>(sortBy: [SortDescriptor(\.sortOrder)])
        return ((try? context.fetch(sorted)) ?? []).map(\.spec)
    }

    /// Everything as stored, not yet decoded. Cheap to read here, and safe to hand to another thread to decode there.
    struct RawSnapshot: Sendable {
        struct Reminder: Sendable {
            var id: UUID
            var title: String
            var data: Data
        }
        struct State: Sendable {
            var reminderID: UUID
            var data: Data
        }
        struct Category: Sendable {
            var id: UUID
            var data: Data
        }

        var reminders: [Reminder] = []
        var states: [State] = []
        /// In the order they're listed.
        var categories: [Category] = []

        /// What `reminders()`, `occurrenceStates()` and `categories()` would return. Slow with a lot stored, so it's
        /// for a background thread.
        func decoded() -> (reminders: [ReminderSpec], states: [OccurrenceState], categories: [CategorySpec]) {
            (reminders.map { ReminderItem.decodeSpec($0.data, id: $0.id, title: $0.title) },
             states.map { OccurrenceRecord.decodeState($0.data, reminderID: $0.reminderID) },
             categories.map { CategoryItem.decodeSpec($0.data, id: $0.id) })
        }
    }

    func rawSnapshot() -> RawSnapshot {
        let sorted = FetchDescriptor<CategoryItem>(sortBy: [SortDescriptor(\.sortOrder)])
        return RawSnapshot(
            reminders: items().map { .init(id: $0.uuid, title: $0.title, data: $0.specData) },
            states: ((try? context.fetch(FetchDescriptor<OccurrenceRecord>())) ?? [])
                .map { .init(reminderID: $0.reminderID, data: $0.stateData) },
            categories: ((try? context.fetch(sorted)) ?? []).map { .init(id: $0.uuid, data: $0.specData) })
    }

    func status(of reminder: ReminderSpec, now: Date = .now) -> ReminderStatus {
        ReminderTimeline.status(of: reminder, states: occurrenceStates(), now: now, calendar: calendar)
    }

    // MARK: Reminders

    /// Adds `spec`, or replaces the reminder with its id. A new schedule starts from a clean slate, since the
    /// recorded occurrences belonged to the old one.
    func save(_ spec: ReminderSpec) {
        if let existing = item(id: spec.id) {
            if Self.schedule(of: existing.spec.trigger) != Self.schedule(of: spec.trigger) {
                deleteRecords(for: spec.id)
            }
            existing.spec = spec
        } else {
            context.insert(ReminderItem(spec: spec))
        }
        commit()
    }

    /// The parts of a trigger that decide when each occurrence is. Pre-alarms, nags and DayMinder only add alerts
    /// around those times, so changing them leaves what's done, snoozed or moved where it was.
    private static func schedule(of trigger: ReminderTrigger) -> ReminderTrigger {
        guard case .time(var time) = trigger else { return trigger }
        time.preAlarmMinutes = []
        time.nag = nil
        time.dayMinder = nil
        return .time(time)
    }

    func delete(id: UUID) {
        deleteRecords(for: id)
        if let item = item(id: id) {
            context.delete(item)
        }
        commit()
    }

    func markDone(id: UUID, occurrence: LocalDateTime? = nil, now: Date = .now) {
        guard let reminder = reminder(id: id) else { return }
        apply(ReminderActions.markDone(reminder, states: occurrenceStates(), occurrence: occurrence, now: now, calendar: calendar))
    }

    /// False if there was nothing to snooze, like a reminder that goes off at a place.
    @discardableResult
    func snooze(id: UUID, until: Date, occurrence: LocalDateTime? = nil, now: Date = .now) -> Bool {
        guard let reminder = reminder(id: id),
              let change = ReminderActions.snooze(
                reminder, states: occurrenceStates(), occurrence: occurrence, until: until, now: now, calendar: calendar)
        else { return false }
        apply(change)
        return true
    }

    /// What moving a reminder by `shift` would change, or nil if it can't move that way.
    func shiftChange(id: UUID, by shift: ReminderActions.Shift, now: Date = .now) -> ReminderChange? {
        guard let reminder = reminder(id: id) else { return nil }
        return ReminderActions.shifted(reminder, states: occurrenceStates(), by: shift, now: now, calendar: calendar)
    }

    /// False if it couldn't move that way, such as into the past.
    @discardableResult
    func shift(id: UUID, by shift: ReminderActions.Shift, now: Date = .now) -> Bool {
        guard let change = shiftChange(id: id, by: shift, now: now) else { return false }
        apply(change)
        return true
    }

    /// Where a reminder is now, and how far it can be moved.
    func moveRange(id: UUID, now: Date = .now) -> ReminderActions.MoveRange? {
        guard let reminder = reminder(id: id) else { return nil }
        return ReminderActions.moveRange(reminder, states: occurrenceStates(), now: now, calendar: calendar)
    }

    /// False if it can't go there, such as into the past.
    @discardableResult
    func move(id: UUID, to date: Date, now: Date = .now) -> Bool {
        guard let reminder = reminder(id: id),
              let change = ReminderActions.moved(reminder, states: occurrenceStates(), to: date, now: now, calendar: calendar)
        else { return false }
        apply(change)
        return true
    }

    /// Takes a finished reminder back out of Done. Its history goes with it, so it picks up from the latest occurrence.
    func reopen(id: UUID) {
        guard var spec = reminder(id: id) else { return }
        spec.isCompleted = false
        spec.completedAt = nil
        deleteRecords(for: id)
        item(id: id)?.spec = spec
        commit()
    }

    /// Takes one finished occurrence of a repeating reminder back out of Done, keeping the rest of its history.
    func reopen(id: UUID, occurrence: LocalDateTime) {
        guard let reminder = reminder(id: id),
              let change = ReminderActions.reopen(reminder, states: occurrenceStates(), occurrence: occurrence)
        else { return }
        apply(change)
    }

    /// Ticks an item in a reminder's checklist.
    func toggleChecklistItem(at index: Int, reminderID: UUID) {
        guard var spec = reminder(id: reminderID) else { return }
        spec.notes = NotesChecklist.toggleItem(at: index, in: spec.notes)
        item(id: reminderID)?.spec = spec
        commit()
    }

    /// Applies a tick made on a notification, which can be out of date.
    func setChecklistItem(at index: Int, isChecked: Bool, reminderID: UUID) {
        guard var spec = reminder(id: reminderID) else { return }
        spec.notes = NotesChecklist.setItem(at: index, isChecked: isChecked, in: spec.notes)
        item(id: reminderID)?.spec = spec
        commit()
    }

    private func apply(_ change: ReminderChange) {
        item(id: change.reminder.id)?.spec = change.reminder
        let records = (try? context.fetch(records(for: change.reminder.id))) ?? []
        for state in change.states {
            if let record = records.first(where: { $0.occurrenceKey == state.occurrence.description }) {
                record.state = state
            } else {
                context.insert(OccurrenceRecord(state: state))
            }
        }
        commit()
    }

    // MARK: Categories

    func save(_ category: CategorySpec) {
        if let existing = categoryItem(id: category.id) {
            existing.spec = category
        } else {
            context.insert(CategoryItem(spec: category))
        }
        commit()
    }

    /// Reminders and timers in the category stay, with no category.
    func deleteCategory(id: UUID) {
        for item in items() where item.categoryID == id {
            var spec = item.spec
            spec.categoryID = nil
            item.spec = spec
        }
        // Timers keep their category only inside the spec, so each one has to be looked at.
        for timer in (try? context.fetch(FetchDescriptor<TimerItem>())) ?? [] where timer.spec.categoryID == id {
            var spec = timer.spec
            spec.categoryID = nil
            timer.spec = spec
        }
        if let category = categoryItem(id: id) {
            context.delete(category)
        }
        commit()
    }

    func moveCategories(from source: IndexSet, to destination: Int) {
        var ordered = categories()
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, var category) in ordered.enumerated() {
            category.sortOrder = index
            categoryItem(id: category.id)?.spec = category
        }
        commit()
    }

    // MARK: Restoring

    /// Swaps everything for what's in a backup.
    func replaceAll(with envelope: BackupEnvelope) {
        try? context.delete(model: ReminderItem.self)
        try? context.delete(model: CategoryItem.self)
        try? context.delete(model: OccurrenceRecord.self)
        for category in envelope.categories { context.insert(CategoryItem(spec: category)) }
        for reminder in envelope.reminders { context.insert(ReminderItem(spec: reminder)) }
        for state in envelope.occurrenceStates { context.insert(OccurrenceRecord(state: state)) }
        commit()
    }

    // MARK: Plumbing

    private func items() -> [ReminderItem] {
        (try? context.fetch(FetchDescriptor<ReminderItem>())) ?? []
    }

    private func item(id: UUID) -> ReminderItem? {
        var descriptor = FetchDescriptor<ReminderItem>(predicate: #Predicate { $0.uuid == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func categoryItem(id: UUID) -> CategoryItem? {
        var descriptor = FetchDescriptor<CategoryItem>(predicate: #Predicate { $0.uuid == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func records(for reminderID: UUID) -> FetchDescriptor<OccurrenceRecord> {
        FetchDescriptor<OccurrenceRecord>(predicate: #Predicate { $0.reminderID == reminderID })
    }

    private func deleteRecords(for reminderID: UUID) {
        for record in (try? context.fetch(records(for: reminderID))) ?? [] {
            context.delete(record)
        }
    }

    private func commit() {
        try? context.save()
        revision += 1
        onChange?()
    }
}
