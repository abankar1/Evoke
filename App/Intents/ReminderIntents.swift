import AppIntents
import Foundation
import ReminderCore

struct ReminderEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reminder"
    static let defaultQuery = ReminderQuery()

    var id: UUID
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(_ spec: ReminderSpec) {
        id = spec.id
        title = spec.title.isEmpty ? "Reminder" : spec.title
    }
}

struct ReminderQuery: EntityStringQuery {
    @MainActor private var active: [ReminderSpec] {
        AppServices.shared.store.reminders().filter { !$0.isCompleted }
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [ReminderEntity] {
        active.filter { identifiers.contains($0.id) }.map(ReminderEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [ReminderEntity] {
        active.filter { $0.title.localizedStandardContains(string) }.map(ReminderEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [ReminderEntity] {
        active.map(ReminderEntity.init)
    }
}

struct TimerEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Timer"
    static let defaultQuery = TimerQuery()

    var id: UUID
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(_ spec: TimerSpec) {
        id = spec.id
        title = spec.title.isEmpty ? "Timer" : spec.title
    }
}

struct TimerQuery: EntityStringQuery {
    @MainActor private var saved: [TimerSpec] {
        AppServices.shared.timers.savedTimers()
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [TimerEntity] {
        saved.filter { identifiers.contains($0.id) }.map(TimerEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [TimerEntity] {
        saved.filter { $0.title.localizedStandardContains(string) }.map(TimerEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [TimerEntity] {
        saved.map(TimerEntity.init)
    }
}

struct CreateReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Reminder"
    static let description = IntentDescription("Adds a reminder, at a time if you give one.")

    @Parameter(title: "Title", requestValueDialog: "What should I remind you about?")
    var reminderTitle: String

    @Parameter(title: "When", requestValueDialog: "When should I remind you?")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Remind me about \(\.$reminderTitle) at \(\.$date)")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        let start = date.map { LocalDateTime($0, calendar: services.store.calendar) }
        services.store.save(services.settings.newReminder(title: reminderTitle, start: start))
        await services.coordinator.settle()
        guard let date else { return .result(dialog: "Added \(reminderTitle).") }
        return .result(dialog: "Okay, I'll remind you about \(reminderTitle) at \(date.formatted(date: .abbreviated, time: .shortened)).")
    }
}

struct MarkReminderDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Reminder Done"
    static let description = IntentDescription("Finishes a reminder, or its current occurrence if it repeats.")

    @Parameter(title: "Reminder", requestValueDialog: "Which reminder?")
    var reminder: ReminderEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Mark \(\.$reminder) done")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = AppServices.shared.coordinator
        await coordinator.markDone(reminder.id)
        await coordinator.settle()
        return .result(dialog: "Done: \(reminder.title).")
    }
}

struct SnoozeReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Snooze Reminder"
    static let description = IntentDescription("Moves a reminder that's due to later.")

    @Parameter(title: "Reminder", requestValueDialog: "Which reminder?")
    var reminder: ReminderEntity

    @Parameter(title: "Minutes", default: 10, requestValueDialog: "For how many minutes?")
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Snooze \(\.$reminder) for \(\.$minutes) minutes")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = AppServices.shared.coordinator
        let snoozed = await coordinator.snooze(reminder.id, until: .now.addingTimeInterval(TimeInterval(max(1, minutes) * 60)))
        await coordinator.settle()
        guard snoozed else { return .result(dialog: "\(reminder.title) can't be snoozed.") }
        return .result(dialog: "Snoozed \(reminder.title) for \(minutes) minutes.")
    }
}

struct StartTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let description = IntentDescription("Starts a saved timer, or a new one for the minutes you give.")

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    @Parameter(title: "Minutes", requestValueDialog: "For how many minutes?")
    var minutes: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$timer) for \(\.$minutes) minutes")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        if let timer {
            await services.timers.start(id: timer.id)
            await services.coordinator.settle()
            return .result(dialog: "Started \(timer.title).")
        }
        let length: Int
        if let minutes {
            length = minutes
        } else {
            length = try await $minutes.requestValue()
        }
        await services.timers.startQuick(duration: TimeInterval(max(1, length) * 60), message: "")
        await services.coordinator.settle()
        return .result(dialog: "Started a timer for \(length) minutes.")
    }
}

struct NudgeShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .orange }

    @AppShortcutsBuilder static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateReminderIntent(),
            phrases: [
                "Add a reminder in \(.applicationName)",
                "Remind me with \(.applicationName)",
                "New \(.applicationName) reminder",
            ],
            shortTitle: "New Reminder", systemImageName: "bell.badge")
        AppShortcut(
            intent: StartTimerIntent(),
            phrases: [
                "Start a timer in \(.applicationName)",
                "Start a \(.applicationName) timer",
                "Start \(\.$timer) in \(.applicationName)",
            ],
            shortTitle: "Start Timer", systemImageName: "timer")
        AppShortcut(
            intent: MarkReminderDoneIntent(),
            phrases: [
                "Mark a reminder done in \(.applicationName)",
                "Mark \(\.$reminder) done in \(.applicationName)",
            ],
            shortTitle: "Mark Done", systemImageName: "checkmark.circle")
        AppShortcut(
            intent: SnoozeReminderIntent(),
            phrases: [
                "Snooze a reminder in \(.applicationName)",
                "Snooze \(\.$reminder) in \(.applicationName)",
            ],
            shortTitle: "Snooze", systemImageName: "zzz")
    }
}
