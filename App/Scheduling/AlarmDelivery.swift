import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import EvokeCore
import SwiftUI

enum AlarmAccess: Sendable {
    case notDetermined, allowed, denied
    /// This iOS can't ring alarms: AlarmKit arrived in iOS 26, and the alert Evoke shows needs 26.1.
    case unavailable

    /// False when an alarm would arrive as a notification instead: turned off in Settings, or an iOS without alarms.
    var canRing: Bool { self != .denied && self != .unavailable }
}

/// Alarms need iOS 26.1. Before that, everything set to ring as an alarm arrives as a notification.
enum AlarmSupport {
    static var isAvailable: Bool {
        if #available(iOS 26.1, *) { return true }
        return false
    }

    /// AlarmKit itself where this iOS has it, and otherwise a stand-in that never has an alarm.
    @MainActor static func systemClient() -> AlarmClient {
        if #available(iOS 26.1, *) { return SystemAlarmClient() }
        return NoAlarmClient()
    }
}

/// An alarm the system holds.
struct ExistingAlarm: Hashable, Sendable {
    enum State: Hashable, Sendable {
        case waiting, countingDown, paused, ringing
    }

    /// Where a countdown stands by AlarmKit's own clock, which knows when Pause, Resume or Repeat was pressed even if
    /// the app wasn't running then.
    enum Clock: Hashable, Sendable {
        case countingDown(start: Date, end: Date)
        case paused(remaining: TimeInterval)
    }

    var id: UUID
    var state: State
    /// Nil when iOS doesn't say, in which case the app goes by when it noticed the change.
    var clock: Clock?

    /// False once it's ringing, counting down or paused, when it can't be taken away from under the user.
    var isWaiting: Bool { state == .waiting }
}

/// What to ask AlarmKit for. Plain values, so the mapping from the planner can be tested where AlarmKit can't run.
struct AlarmRequest: Hashable, Sendable {
    enum When: Hashable, Sendable {
        case date(Date)
        case weekly(WeekdaySet, hour: Int, minute: Int)
        /// Starts counting down straight away.
        case countdown(TimeInterval)
    }

    enum Button: Hashable, Sendable {
        /// Rings again this long after it's pressed. The app does the snoozing, so it shows in the list.
        case snooze(TimeInterval)
        /// Ends the ring and finishes the reminder, for alarms whose Stop only silences this ring.
        case done
        /// Runs the same timer again.
        case `repeat`(TimeInterval)
        /// Ends a queue, which Stop doesn't: it only silences that step.
        case endTimer
    }

    var id: UUID
    var title: String
    /// The title on the Lock Screen while it counts down, if it's different.
    var countdownTitle: String?
    var timerID: UUID?
    var when: When
    var button: Button?
    /// In the app bundle; nil for the system's alarm sound.
    var soundFile: String?
    var reference: AlertReference?
    /// Whether the system Stop button also finishes the reminder. It's left off where more alerts follow, so Stop can
    /// mean "not this one" and Done can mean "that's it".
    var stopFinishesReminder: Bool
    /// Whether the system Stop button also ends the timer, on the last alarm of a queue. Without it, the timer's Lock
    /// Screen card would stay up after the queue was over, because nothing else wakes the app to take it down.
    var stopEndsTimer = false

    init(
        id: UUID, timerID: UUID, title: String, countdownTitle: String, when: When, button: Button, soundID: String,
        stopEndsTimer: Bool = false
    ) {
        self.id = id
        self.timerID = timerID
        self.title = title
        self.countdownTitle = countdownTitle
        self.when = when
        self.button = button
        self.stopEndsTimer = stopEndsTimer
        stopFinishesReminder = false
        let sound = SoundCatalog.shared.sound(id: soundID)
        soundFile = sound?.alarmFile ?? sound?.file
    }

    /// Nil for a schedule AlarmKit has no way to express. The planner doesn't produce those, but a notification is
    /// still better than nothing if it ever does.
    init?(alert: PlannedAlert) {
        switch alert.trigger {
        case .once(let date):
            when = .date(date)
        case .repeating(.weekly(let days, let hour, let minute)):
            when = .weekly(days, hour: hour, minute: minute)
        default:
            return nil
        }
        id = alert.id
        title = alert.kind == .preAlarm ? "\(alert.title) (\(alert.body))" : alert.title
        if case .reminder(let reminderID) = alert.owner {
            reference = AlertReference(reminderID: reminderID, occurrence: alert.occurrence)
        }
        if alert.kind == .preAlarm {
            button = nil
            stopFinishesReminder = false
        } else if alert.isNagging {
            button = .done
            stopFinishesReminder = false
        } else {
            button = .snooze(TimeInterval(alert.snoozeMinutes * 60))
            stopFinishesReminder = true
        }
        let sound = SoundCatalog.shared.sound(id: alert.soundID)
        soundFile = sound?.alarmFile ?? sound?.file
    }
}

/// The parts of AlarmKit the app uses, so scheduling can be tested in the Simulator, which refuses the real thing.
@MainActor
protocol AlarmClient {
    var access: AlarmAccess { get }
    func requestAccess() async -> AlarmAccess
    func alarms() -> [ExistingAlarm]
    func schedule(_ request: AlarmRequest) async throws
    func cancel(_ id: UUID)
    func stop(_ id: UUID)
    func pause(_ id: UUID)
    func resume(_ id: UUID)
    /// Calls back whenever the system's alarms change, until the task is cancelled.
    func watchChanges(_ onChange: @escaping @MainActor () -> Void) -> Task<Void, Never>
}

/// For iOS before 26.1, which has no alarms. Its access is `.unavailable`, so the planner and the timers send
/// notifications instead, and nothing ever reaches `schedule`.
struct NoAlarmClient: AlarmClient {
    struct Unavailable: Error {}

    var access: AlarmAccess { .unavailable }
    func requestAccess() async -> AlarmAccess { .unavailable }
    func alarms() -> [ExistingAlarm] { [] }
    func schedule(_ request: AlarmRequest) async throws { throw Unavailable() }
    func cancel(_ id: UUID) {}
    func stop(_ id: UUID) {}
    func pause(_ id: UUID) {}
    func resume(_ id: UUID) {}
    func watchChanges(_ onChange: @escaping @MainActor () -> Void) -> Task<Void, Never> { Task {} }
}

@available(iOS 26.1, *)
struct SystemAlarmClient: AlarmClient {
    var access: AlarmAccess {
        Self.access(from: AlarmManager.shared.authorizationState)
    }

    func requestAccess() async -> AlarmAccess {
        guard let state = try? await AlarmManager.shared.requestAuthorization() else { return .denied }
        return Self.access(from: state)
    }

    private static func access(from state: AlarmManager.AuthorizationState) -> AlarmAccess {
        switch state {
        case .authorized: .allowed
        case .denied: .denied
        default: .notDetermined
        }
    }

    func alarms() -> [ExistingAlarm] {
        let clocks = Self.clocks()
        return ((try? AlarmManager.shared.alarms) ?? []).map { alarm in
            let state: ExistingAlarm.State = switch alarm.state {
            case .countdown: .countingDown
            case .paused: .paused
            case .alerting: .ringing
            default: .waiting
            }
            // Only trusted when it agrees with the alarm, since the card can lag a moment behind it.
            var clock = clocks[alarm.id]
            switch (state, clock) {
            case (.countingDown, .countingDown?), (.paused, .paused?): break
            default: clock = nil
            }
            return ExistingAlarm(id: alarm.id, state: state, clock: clock)
        }
    }

    /// The countdowns AlarmKit is showing on the Lock Screen, which carry its exact start and end times.
    private static func clocks() -> [UUID: ExistingAlarm.Clock] {
        var clocks: [UUID: ExistingAlarm.Clock] = [:]
        for activity in Activity<AlarmAttributes<ReminderAlarmMetadata>>.activities {
            let state = activity.content.state
            switch state.mode {
            case .countdown(let countdown):
                clocks[state.alarmID] = .countingDown(start: countdown.startDate, end: countdown.fireDate)
            case .paused(let paused):
                clocks[state.alarmID] = .paused(remaining: max(0, paused.totalCountdownDuration - paused.previouslyElapsedDuration))
            default:
                break
            }
        }
        return clocks
    }

    func cancel(_ id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
    }

    func stop(_ id: UUID) {
        try? AlarmManager.shared.stop(id: id)
    }

    func pause(_ id: UUID) {
        try? AlarmManager.shared.pause(id: id)
    }

    func resume(_ id: UUID) {
        try? AlarmManager.shared.resume(id: id)
    }

    func watchChanges(_ onChange: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            for await _ in AlarmManager.shared.alarmUpdates {
                onChange()
            }
        }
    }

    func schedule(_ request: AlarmRequest) async throws {
        let finish = request.reference.map { ReminderAlarmDoneIntent(reference: $0, alarmID: request.id) }
        let configuration = AlarmManager.AlarmConfiguration<ReminderAlarmMetadata>(
            countdownDuration: Self.countdown(for: request),
            schedule: Self.schedule(for: request.when),
            attributes: AlarmPresentationBuilder.attributes(for: request),
            stopIntent: Self.stopIntent(for: request, finish: finish),
            secondaryIntent: Self.secondaryIntent(for: request, finish: finish),
            sound: request.soundFile.map { .named($0) } ?? .default)
        _ = try await AlarmManager.shared.schedule(id: request.id, configuration: configuration)
    }

    private static func stopIntent(for request: AlarmRequest, finish: ReminderAlarmDoneIntent?) -> (any LiveActivityIntent)? {
        if request.stopFinishesReminder { return finish }
        if request.stopEndsTimer, let timerID = request.timerID { return TimerControlIntent(timerID: timerID, action: .stop) }
        return nil
    }

    private static func secondaryIntent(for request: AlarmRequest, finish: ReminderAlarmDoneIntent?) -> (any LiveActivityIntent)? {
        switch request.button {
        case .done: finish
        case .snooze(let seconds):
            request.reference.map { ReminderAlarmSnoozeIntent(reference: $0, alarmID: request.id, minutes: Int(seconds / 60)) }
        case .endTimer: request.timerID.map { TimerControlIntent(timerID: $0, action: .stop) }
        default: nil
        }
    }

    /// Only timers count down. A reminder's snooze is a new alarm from the app, so nothing sits on the Lock Screen.
    nonisolated static func countdown(for request: AlarmRequest) -> Alarm.CountdownDuration? {
        var preAlert: TimeInterval?
        var postAlert: TimeInterval?
        if case .countdown(let seconds) = request.when { preAlert = seconds }
        if case .repeat(let seconds) = request.button { postAlert = seconds }
        return preAlert == nil && postAlert == nil ? nil : Alarm.CountdownDuration(preAlert: preAlert, postAlert: postAlert)
    }

    private static func schedule(for when: AlarmRequest.When) -> Alarm.Schedule? {
        switch when {
        case .date(let date):
            return .fixed(date)
        case .weekly(let days, let hour, let minute):
            let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
            let time = Alarm.Schedule.Relative.Time(hour: hour, minute: minute)
            return .relative(.init(time: time, repeats: .weekly(days.days.map { weekdays[$0.rawValue - 1] })))
        case .countdown:
            return nil
        }
    }
}

@available(iOS 26.1, *)
enum AlarmPresentationBuilder {
    /// ActivityKit refuses attributes over about 4,096 bytes of JSON, and every title and button takes up about a
    /// kilobyte of that. Whether AlarmKit applies the same limit isn't known, so alarms stay under it.
    static let sizeLimit = 4_000

    private static let tint = Color(red: 0.91, green: 0.36, blue: 0.21)
    private static let shortestTitle = 12

    /// The alarm's look, with a reminder's title shortened only as far as it takes to fit. A timer's Pause and Resume
    /// can't fit whatever the title, so it goes in whole: if iOS refuses it, it falls back to a notification.
    static func attributes(for request: AlarmRequest) -> AlarmAttributes<ReminderAlarmMetadata> {
        if request.timerID != nil { return timerAttributes(for: request) }
        var title = request.title
        var attributes = attributes(title: title, request: request)
        var excess = size(of: attributes) - sizeLimit
        while excess > 0, title.count > shortestTitle {
            // Each title is stored several times over, so one character costs more than one byte.
            let length = max(shortestTitle, title.count - max(2, excess / 4))
            title = String(title.prefix(length)).trimmingCharacters(in: .whitespaces) + "…"
            attributes = Self.attributes(title: title, request: request)
            excess = size(of: attributes) - sizeLimit
        }
        return attributes
    }

    static func size(of attributes: AlarmAttributes<ReminderAlarmMetadata>) -> Int {
        (try? JSONEncoder().encode(attributes).count) ?? 0
    }

    private static func attributes(title: String, request: AlarmRequest) -> AlarmAttributes<ReminderAlarmMetadata> {
        var alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title))
        switch request.button {
        case .snooze(let seconds):
            let length = RuleDescriber.duration(minutes: Int(seconds / 60))
            alert.secondaryButton = AlarmButton(
                text: LocalizedStringResource(stringLiteral: "Snooze \(length)"), textColor: .white, systemImageName: "zzz")
            alert.secondaryButtonBehavior = .custom
        case .done:
            alert.secondaryButton = AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark")
            alert.secondaryButtonBehavior = .custom
        default:
            break
        }
        // No countdown screen: a reminder only ever shows when it rings.
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: ReminderAlarmMetadata(kind: .reminder, ownerID: request.reference?.reminderID),
            tintColor: tint)
    }

    private static func timerAttributes(for request: AlarmRequest) -> AlarmAttributes<ReminderAlarmMetadata> {
        let name = LocalizedStringResource(stringLiteral: request.countdownTitle ?? request.title)
        var alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: request.title))
        var kind = ReminderAlarmMetadata.Kind.timer
        var countdown: AlarmPresentation.Countdown?
        var paused: AlarmPresentation.Paused?
        switch request.button {
        case .repeat:
            alert.secondaryButton = AlarmButton(text: "Repeat", textColor: .white, systemImageName: "arrow.counterclockwise")
            alert.secondaryButtonBehavior = .countdown
            let pause = AlarmButton(text: "Pause", textColor: .white, systemImageName: "pause.fill")
            let resume = AlarmButton(text: "Resume", textColor: .white, systemImageName: "play.fill")
            countdown = AlarmPresentation.Countdown(title: name, pauseButton: pause)
            paused = AlarmPresentation.Paused(title: name, resumeButton: resume)
        default:
            alert.secondaryButton = AlarmButton(text: "End Timer", textColor: .white, systemImageName: "stop.fill")
            alert.secondaryButtonBehavior = .custom
            kind = .queueStep
        }
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert, countdown: countdown, paused: paused),
            metadata: ReminderAlarmMetadata(kind: kind, ownerID: request.timerID),
            tintColor: tint)
    }
}

/// Done on a ringing alarm. It runs in the app, which iOS starts in the background if it has to. Nothing depends on it
/// for safety: if iOS ever skips it, the reminder just stays in Due.
struct ReminderAlarmDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark Reminder Done"
    static let isDiscoverable = false

    @Parameter(title: "Reminder") var reference: String
    @Parameter(title: "Alarm") var alarmID: String

    init() {}

    init(reference: AlertReference, alarmID: UUID) {
        self.reference = reference.token
        self.alarmID = alarmID.uuidString
    }

    @MainActor func perform() async throws -> some IntentResult {
        // A custom button leaves the alarm ringing, and the system's Stop has already ended it.
        if #available(iOS 26.0, *), let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        if let reference = AlertReference(token: reference) {
            let coordinator = AppServices.shared.coordinator
            await coordinator.markDone(reference.reminderID, occurrence: reference.occurrence)
            await coordinator.settle()
        }
        return .result()
    }
}

/// Snooze on a ringing reminder alarm. The app snoozes it rather than AlarmKit, so the reminder shows as snoozed in
/// the list and nothing counts down on the Lock Screen until it rings again.
struct ReminderAlarmSnoozeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze Reminder"
    static let isDiscoverable = false

    @Parameter(title: "Reminder") var reference: String
    @Parameter(title: "Alarm") var alarmID: String
    @Parameter(title: "Minutes") var minutes: Int

    init() {}

    init(reference: AlertReference, alarmID: UUID, minutes: Int) {
        self.reference = reference.token
        self.alarmID = alarmID.uuidString
        self.minutes = minutes
    }

    @MainActor func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: alarmID) else { return .result() }
        guard let reference = AlertReference(token: reference) else {
            // A custom button leaves the alarm ringing, so it has to stop whatever else goes wrong.
            if #available(iOS 26.0, *) { try? AlarmManager.shared.stop(id: id) }
            return .result()
        }
        await AppServices.shared.coordinator.snoozeAlarm(id, reference: reference, minutes: minutes)
        return .result()
    }
}
