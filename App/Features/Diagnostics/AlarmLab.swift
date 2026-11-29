#if DEBUG
import ActivityKit
import AlarmKit
import Foundation
import Observation
import SwiftUI

@available(iOS 26.1, *)
@MainActor @Observable
final class AlarmLab {
    typealias Configuration = AlarmManager.AlarmConfiguration<ReminderAlarmMetadata>

    /// What a test alarm offers beside the system Stop button.
    private enum SecondaryButton {
        case none, snooze, done
    }

    /// What the app does to a test alarm once it's ringing.
    private enum WhileRinging {
        case stop, cancel
    }

    private static let limitCeiling = 300
    private static let pauseButton = AlarmButton(text: "Pause", textColor: .orange, systemImageName: "pause.fill")
    private static let resumeButton = AlarmButton(text: "Resume", textColor: .orange, systemImageName: "play.fill")

    private(set) var authorization = AlarmManager.shared.authorizationState
    private(set) var alarms: [Alarm] = []
    private(set) var log = LabLog.lines()
    private(set) var isMeasuringLimit = false

    var appGroupStatus: String {
        AppGroup.containerURL == nil ? "Missing" : "OK"
    }

    @ObservationIgnored private var knownStates: [Alarm.ID: Alarm.State] = [:]
    @ObservationIgnored private var whileRinging: [Alarm.ID: WhileRinging] = [:]

    // MARK: Watching

    func watchAlarms() async {
        if let current = try? AlarmManager.shared.alarms {
            knownStates = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0.state) })
            alarms = current
        }
        for await updated in AlarmManager.shared.alarmUpdates {
            apply(updated)
        }
    }

    func watchAuthorization() async {
        for await state in AlarmManager.shared.authorizationUpdates {
            authorization = state
        }
    }

    private func apply(_ updated: [Alarm]) {
        if !isMeasuringLimit {
            logChanges(to: updated)
        }
        knownStates = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0.state) })
        alarms = updated
        refreshLog()
    }

    private func logChanges(to updated: [Alarm]) {
        for alarm in updated where knownStates[alarm.id] != alarm.state {
            let previous = knownStates[alarm.id].map { "\($0)" } ?? "new"
            LabLog.record("state", "\(alarm.id.short) \(previous) -> \(alarm.state)")
            if alarm.state == .alerting, let action = whileRinging.removeValue(forKey: alarm.id) {
                perform(action, on: alarm.id)
            }
        }
        for id in knownStates.keys where !updated.contains(where: { $0.id == id }) {
            LabLog.record("state", "\(id.short) removed")
        }
    }

    private func perform(_ action: WhileRinging, on id: Alarm.ID) {
        Task {
            try? await Task.sleep(for: .seconds(4))
            attempt("\(action) \(id.short)") {
                switch action {
                case .stop: try AlarmManager.shared.stop(id: id)
                case .cancel: try AlarmManager.shared.cancel(id: id)
                }
            }
        }
    }

    // MARK: Actions

    func requestAuthorization() async {
        do {
            authorization = try await AlarmManager.shared.requestAuthorization()
            record("permission", "\(authorization)")
        } catch {
            record("permission", "failed: \(error)")
        }
    }

    func run(_ experiment: AlarmExperiment) async {
        record("run", experiment.title)
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        do {
            switch experiment {
            case .ignoredRing:
                try await place(experiment, schedule: .in(10))
            case .alarmSound:
                try await place(experiment, schedule: .in(10), sound: .named(AlarmExperiment.alarmSoundFile))
            case .shortSound:
                try await place(experiment, schedule: .in(10), sound: .named(AlarmExperiment.shortSoundFile))
            case .countdownToTime:
                try await place(experiment, schedule: .in(60), countdown: .init(preAlert: 30, postAlert: nil))
            case .snooze:
                try await place(experiment, schedule: .in(10), countdown: .init(preAlert: nil, postAlert: 30), button: .snooze)
            case .buttonsAfterForceQuit:
                try await place(experiment, schedule: .in(45), button: .done)
            case .stopWhileRinging:
                whileRinging[try await place(experiment, schedule: .in(5))] = .stop
            case .cancelWhileRinging:
                whileRinging[try await place(experiment, schedule: .in(5))] = .cancel
            case .weeklyRepeat:
                try await place(experiment, schedule: .nextMinuteEveryWeek())
            case .pauseResume:
                try await place(experiment, schedule: nil, countdown: .init(preAlert: 60, postAlert: nil), pausable: true)
            case .survivesRestart:
                try await place(experiment, schedule: .in(5 * 60))
            case .longTimer:
                try await place(experiment, schedule: nil, countdown: .init(preAlert: 9 * 3600, postAlert: nil), pausable: true)
            case .limit:
                await measureLimit()
            case .longTitle:
                let title = String(repeating: "A long reminder title. ", count: 15)
                try await place(experiment, title: title, schedule: .in(30), countdown: .init(preAlert: 20, postAlert: 30), button: .snooze)
            case .liveActivity:
                try await showLiveActivity()
            }
        } catch {
            record("failed", "\(experiment.title): \(error)")
        }
    }

    func pause(_ id: Alarm.ID) {
        attempt("pause \(id.short)") { try AlarmManager.shared.pause(id: id) }
    }

    func resume(_ id: Alarm.ID) {
        attempt("resume \(id.short)") { try AlarmManager.shared.resume(id: id) }
    }

    func stop(_ id: Alarm.ID) {
        attempt("stop \(id.short)") { try AlarmManager.shared.stop(id: id) }
    }

    func cancel(_ id: Alarm.ID) {
        attempt("cancel \(id.short)") { try AlarmManager.shared.cancel(id: id) }
    }

    func cancelAll() {
        for alarm in alarms {
            cancel(alarm.id)
        }
    }

    func addNote(_ text: String) {
        record("note", text)
    }

    func clearLog() {
        LabLog.clear()
        refreshLog()
    }

    func refreshLog() {
        log = LabLog.lines()
    }

    // MARK: Scheduling

    @discardableResult
    private func place(
        _ experiment: AlarmExperiment,
        title: String? = nil,
        schedule: Alarm.Schedule?,
        countdown: Alarm.CountdownDuration? = nil,
        button: SecondaryButton = .none,
        pausable: Bool = false,
        sound: AlertConfiguration.AlertSound = .default
    ) async throws -> Alarm.ID {
        let id = UUID()
        let attributes = attributes(title: title ?? experiment.title, button: button, countsDown: countdown != nil, pausable: pausable)
        let configuration = Configuration(
            countdownDuration: countdown,
            schedule: schedule,
            attributes: attributes,
            stopIntent: LabStopIntent(alarmID: id),
            secondaryIntent: button == .done ? LabDoneIntent(alarmID: id) : nil,
            sound: sound
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
        let bytes = (try? JSONEncoder().encode(attributes).count) ?? 0
        record("scheduled", "\(id.short) \(experiment.title) \(schedule.map { "\($0)" } ?? "timer") \(bytes) bytes")
        return id
    }

    /// Only what the alarm can use: each title and button adds about a kilobyte to the payload.
    private func attributes(title: String, button: SecondaryButton, countsDown: Bool, pausable: Bool) -> AlarmAttributes<ReminderAlarmMetadata> {
        let name = LocalizedStringResource(stringLiteral: title)
        let secondary: AlarmButton? = switch button {
        case .none: nil
        case .snooze: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz")
        case .done: AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark")
        }
        let behavior: AlarmPresentation.Alert.SecondaryButtonBehavior? = switch button {
        case .none: nil
        case .snooze: .countdown
        case .done: .custom
        }
        let presentation = AlarmPresentation(
            alert: .init(title: name, secondaryButton: secondary, secondaryButtonBehavior: behavior),
            countdown: countsDown ? .init(title: name, pauseButton: pausable ? Self.pauseButton : nil) : nil,
            paused: pausable ? .init(title: name, resumeButton: Self.resumeButton) : nil
        )
        return AlarmAttributes(presentation: presentation, metadata: .init(kind: .lab), tintColor: .orange)
    }

    private func measureLimit() async {
        isMeasuringLimit = true
        defer { isMeasuringLimit = false }
        let started = Date.now
        var placed: [Alarm.ID] = []
        let attributes = attributes(title: AlarmExperiment.limit.title, button: .none, countsDown: false, pausable: false)
        do {
            while placed.count < Self.limitCeiling {
                let id = UUID()
                let date = Date.now.addingTimeInterval(30 * 86400 + Double(placed.count) * 60)
                let configuration = Configuration(schedule: .fixed(date), attributes: attributes)
                _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
                placed.append(id)
            }
            record("limit", "none up to \(placed.count)")
        } catch AlarmManager.AlarmError.maximumLimitReached {
            record("limit", "refused after \(placed.count)")
        } catch {
            record("limit", "failed after \(placed.count): \(error)")
        }
        let seconds = Date.now.timeIntervalSince(started)
        record("limit", "took \(seconds.formatted(.number.precision(.fractionLength(2)))) s")
        for id in placed {
            try? AlarmManager.shared.cancel(id: id)
        }
        record("limit", "removed \(placed.count)")
    }

    /// ActivityKit alone, so the widget's layout can be checked where AlarmKit is refused.
    /// ActivityKit caps attributes at 4 KB, which rules out a pause and a resume button together.
    private func showLiveActivity() async throws {
        let id = UUID()
        let started = Date.now
        let running = AlarmPresentationState.Mode.Countdown(
            totalCountdownDuration: 60,
            previouslyElapsedDuration: 0,
            startDate: started,
            fireDate: started.addingTimeInterval(60)
        )
        let name = LocalizedStringResource(stringLiteral: AlarmExperiment.liveActivity.title)
        let presentation = AlarmPresentation(alert: .init(title: name), countdown: .init(title: name, pauseButton: Self.pauseButton))
        let attributes = AlarmAttributes(presentation: presentation, metadata: ReminderAlarmMetadata(kind: .lab), tintColor: .orange)
        let state = AlarmPresentationState(alarmID: id, mode: .countdown(running))
        let activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
        try await Task.sleep(for: .seconds(10))
        let paused = AlarmPresentationState.Mode.Paused(totalCountdownDuration: 60, previouslyElapsedDuration: 10)
        await activity.update(.init(state: .init(alarmID: id, mode: .paused(paused)), staleDate: nil))
        try await Task.sleep(for: .seconds(10))
        await activity.end(nil, dismissalPolicy: .immediate)
        record("activity", "ended")
    }

    // MARK: Logging

    private func attempt(_ label: String, _ body: () throws -> Void) {
        do {
            try body()
            record("did", label)
        } catch {
            record("failed", "\(label): \(error)")
        }
    }

    private func record(_ event: String, _ detail: String) {
        LabLog.record(event, detail)
        refreshLog()
    }
}

extension UUID {
    /// Enough to tell alarms apart in the log.
    var short: String { String(uuidString.prefix(8)) }
}

@available(iOS 26.1, *)
private extension Alarm.Schedule {
    static func `in`(_ seconds: TimeInterval) -> Alarm.Schedule {
        .fixed(.now.addingTimeInterval(seconds))
    }

    /// At least 20 s ahead, so there's time to set up.
    static func nextMinuteEveryWeek() -> Alarm.Schedule {
        let calendar = Calendar.current
        let earliest = Date.now.addingTimeInterval(20)
        let date = calendar.nextDate(after: earliest, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? earliest
        let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        let weekday = weekdays[calendar.component(.weekday, from: date) - 1]
        let time = Relative.Time(hour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date))
        return .relative(.init(time: time, repeats: .weekly([weekday])))
    }
}
#endif
