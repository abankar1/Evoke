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

    @Parameter(title: "Minutes", default: 10, inclusiveRange: (1, 1_440), requestValueDialog: "For how many minutes?")
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Snooze \(\.$reminder) for \(\.$minutes) minutes")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        // Snoozing one that hasn't gone off yet would pull it forward to ring in a few minutes instead.
        guard let spec = services.store.reminder(id: reminder.id),
              SnoozeReminderIntent.canSnooze(services.store.status(of: spec))
        else { return .result(dialog: "\(reminder.title) isn't due yet.") }
        let used = IntentMinutes.clamped(minutes, to: IntentMinutes.snoozeRange)
        let snoozed = await services.coordinator.snooze(reminder.id, until: .now.addingTimeInterval(IntentMinutes.seconds(used)))
        await services.coordinator.settle()
        guard snoozed else { return .result(dialog: "\(reminder.title) can't be snoozed.") }
        return .result(dialog: "Snoozed \(reminder.title) for \(used) minutes.")
    }

    /// Due, or already snoozed and so pushed back once more. A snooze that ends after the next time it's set for
    /// is still listed, but that next time comes first, so snoozing then would pull it forward.
    static func canSnooze(_ status: ReminderStatus) -> Bool {
        if status.section == .due { return true }
        guard let until = status.snoozedUntil else { return false }
        return status.nextDate == until
    }
}

/// A timer started from Siri or Shortcuts runs with the app in the background, and iOS only lets a Live Activity
/// start from there when the intent says it's one that shows one.
struct StartTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let description = IntentDescription("Starts a saved timer, or a new one for the minutes you give.")

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    @Parameter(title: "Minutes", inclusiveRange: (1, 10_080), requestValueDialog: "For how many minutes?")
    var minutes: Int?

    /// A saved timer runs for its own length, so Minutes only shows when there isn't one.
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Start \(\.$timer)")
        } otherwise: {
            Summary("Start a timer for \(\.$minutes) minutes")
        }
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
        let used = IntentMinutes.clamped(length, to: IntentMinutes.timerRange)
        await services.timers.startQuick(duration: IntentMinutes.seconds(used), message: "")
        await services.coordinator.settle()
        return .result(dialog: "Started a timer for \(used) minutes.")
    }
}

/// Minutes said to Siri or typed into Shortcuts can be anything, so they're kept in range before they're used and
/// before they're read back, which also stops a huge number overflowing when it's turned into seconds.
enum IntentMinutes {
    static let snoozeRange = 1...1_440
    /// A timer can run for up to 7 days.
    static let timerRange = 1...10_080

    static func clamped(_ minutes: Int, to range: ClosedRange<Int>) -> Int {
        min(max(minutes, range.lowerBound), range.upperBound)
    }

    static func seconds(_ minutes: Int) -> TimeInterval {
        TimeInterval(minutes) * 60
    }
}

/// Siri only learns the names in phrases like "Start Eggs in Evoke" when told the timers or reminders have changed.
/// Changes tend to come in bursts, such as a restore or a few quick edits, so it waits for a quiet moment and tells
/// Siri once rather than after every save.
@MainActor
final class ShortcutNamesUpdater {
    private let delay: Duration
    private let update: @MainActor () -> Void
    private var pending: Task<Void, Never>?

    init(delay: Duration = .seconds(2), update: @escaping @MainActor () -> Void = { EvokeShortcuts.updateAppShortcutParameters() }) {
        self.delay = delay
        self.update = update
    }

    /// Something was saved. Each call pushes the update back, so a burst of them ends in one.
    func namesMayHaveChanged() {
        pending?.cancel()
        pending = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.update()
        }
    }

    /// At launch, when there's nothing to wait for.
    func updateNow() {
        pending?.cancel()
        pending = nil
        update()
    }
}

struct EvokeShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .orange } // Matches Theme.Palette.timer; Shortcuts takes only its own colours.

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
