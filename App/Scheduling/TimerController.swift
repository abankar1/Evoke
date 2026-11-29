import ActivityKit
import Foundation
import Observation
import EvokeCore
import SwiftData

/// The parts of ActivityKit timers use, so they can be tested without putting anything on a Lock Screen.
@MainActor
protocol TimerActivityClient {
    func show(timerID: UUID, title: String, symbolName: String, state: TimerActivityAttributes.ContentState)
    func end(timerID: UUID)
    func activeTimerIDs() -> [UUID]
}

struct SystemTimerActivities: TimerActivityClient {
    func show(timerID: UUID, title: String, symbolName: String, state: TimerActivityAttributes.ContentState) {
        let content = ActivityContent(state: state, staleDate: state.endDate)
        if Self.activity(for: timerID) == nil {
            let attributes = TimerActivityAttributes(timerID: timerID, title: title, symbolName: symbolName)
            _ = try? Activity.request(attributes: attributes, content: content)
        } else {
            Task {
                let activity = Self.activity(for: timerID)
                await activity?.update(content)
            }
        }
    }

    func end(timerID: UUID) {
        Task {
            let activity = Self.activity(for: timerID)
            await activity?.end(nil, dismissalPolicy: .immediate)
        }
    }

    func activeTimerIDs() -> [UUID] {
        Activity<TimerActivityAttributes>.activities.map(\.attributes.timerID)
    }

    /// Looked up where it's used, because an activity can't be handed from one task to another.
    private nonisolated static func activity(for timerID: UUID) -> Activity<TimerActivityAttributes>? {
        Activity<TimerActivityAttributes>.activities.first { $0.attributes.timerID == timerID }
    }
}

/// Runs timers, and keeps AlarmKit and the Live Activity in step with them. AlarmKit has the last word on alarm
/// countdowns, because they can be paused, repeated or stopped from iOS's own screens with the app not running, so
/// the app catches up with it whenever it wakes.
@MainActor @Observable
final class TimerController {
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let alarms: AlarmClient
    @ObservationIgnored private let activities: TimerActivityClient
    @ObservationIgnored private let asksForPermission: Bool
    @ObservationIgnored private let calendar: () -> Calendar
    @ObservationIgnored private let now: () -> Date

    /// Runs after each change, for anything that follows the timers (the notification schedule).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Waits for that to finish. A Lock Screen button can wake the app just for a moment, and iOS may suspend it
    /// again before a timer's notification has been added or taken away.
    @ObservationIgnored var settle: () async -> Void = {}

    /// Timers between being marked as running and AlarmKit having them. An alarm missing now doesn't mean it's over.
    @ObservationIgnored private var scheduling: Set<UUID> = []
    @ObservationIgnored private var alarmWatch: Task<Void, Never>?

    init(
        context: ModelContext, alarms: AlarmClient = AlarmSupport.systemClient(),
        activities: TimerActivityClient = SystemTimerActivities(), asksForPermission: Bool = true,
        calendar: @escaping () -> Calendar = { Calendar.reminders() }, now: @escaping () -> Date = { .now }
    ) {
        self.context = context
        self.alarms = alarms
        self.activities = activities
        self.asksForPermission = asksForPermission
        self.calendar = calendar
        self.now = now
    }

    func activate() {
        TimerControlAction.handler = { [weak self] id, action in
            await self?.perform(action, on: id)
            await self?.settle()
        }
        alarmWatch = alarms.watchChanges { [weak self] in self?.sync() }
        sync()
    }

    private func perform(_ action: TimerControlAction, on id: UUID) async {
        switch action {
        case .pause: await pause(id: id)
        case .resume: await resume(id: id)
        case .stop: stop(id: id)
        }
    }

    // MARK: Saved timers

    func savedTimers() -> [TimerSpec] {
        items().filter { !$0.isQuick }.map(\.spec)
    }

    func save(_ spec: TimerSpec) {
        if let existing = item(id: spec.id) {
            existing.spec = spec
        } else {
            context.insert(TimerItem(spec: spec))
        }
        commit()
    }

    /// Stops everything and swaps the saved timers for these, when restoring a backup.
    func replaceAll(with specs: [TimerSpec]) {
        for item in items() {
            removeAlarms(for: item)
            activities.end(timerID: item.uuid)
            context.delete(item)
        }
        for spec in specs {
            context.insert(TimerItem(spec: spec))
        }
        commit()
    }

    func delete(id: UUID) {
        guard let item = item(id: id) else { return }
        end(item)
        context.delete(item)
        commit()
    }

    // MARK: Running

    /// A one-off that goes away when it's stopped.
    func startQuick(duration: TimeInterval, message: String, title: String = "Timer") async {
        let item = TimerItem(spec: TimerSpec(
            title: title, message: message, kind: .countdown(duration: TimerMath.clampedDuration(duration))))
        item.isQuick = true
        context.insert(item)
        await start(id: item.uuid)
    }

    /// Starts from the beginning, whatever it was doing.
    func start(id: UUID) async {
        guard let item = item(id: id) else { return }
        if item.spec.alertStyle == .alarm, alarms.access == .notDetermined, asksForPermission {
            _ = await alarms.requestAccess()
        }
        removeAlarms(for: item)
        item.run = item.run.started(at: now())
        await scheduleAlarms(for: item)
        refreshActivity(for: item)
        commit()
    }

    func pause(id: UUID) async {
        // A timer that's run out has nothing left to pause, whatever a stale button says.
        guard let item = item(id: id), TimerDisplay(kind: item.spec.kind, run: item.run, at: now()).phase == .running else { return }
        if usesAlarmCountdown(item) {
            alarmIDs(for: item).forEach(alarms.pause)
        } else {
            removeAlarms(for: item)
        }
        item.run = item.run.paused(at: now())
        refreshActivity(for: item)
        commit()
    }

    func resume(id: UUID) async {
        guard let item = item(id: id), item.run.isPaused else { return }
        let keepsItsAlarm = usesAlarmCountdown(item)
        item.run = item.run.resumed(at: now())
        if keepsItsAlarm {
            alarmIDs(for: item).forEach(alarms.resume)
        } else {
            await scheduleAlarms(for: item)
        }
        refreshActivity(for: item)
        commit()
    }

    /// Ends the run. A quick timer goes with it.
    func stop(id: UUID) {
        guard let item = item(id: id) else { return }
        end(item)
        commit()
    }

    private func end(_ item: TimerItem) {
        removeAlarms(for: item)
        activities.end(timerID: item.uuid)
        if item.isQuick {
            context.delete(item)
        } else {
            item.run = item.run.reset()
            item.runUsesAlarms = false
        }
    }

    /// Timers whose alerts are notifications, for the planner. The rest are AlarmKit's to ring.
    func notificationEntries() -> [TimerEntry] {
        items().filter { $0.run.isRunning && !$0.runUsesAlarms }.map { TimerEntry(spec: $0.spec, run: $0.run) }
    }

    // MARK: Catching up

    /// Brings every timer into line with what's happened while the app wasn't looking.
    func sync() {
        let held = Dictionary(alarms.alarms().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for item in items() where item.run.startedAt != nil || item.run.isPaused {
            if usesAlarmCountdown(item), !scheduling.contains(item.uuid) {
                changed = catchUp(item, alarm: alarmIDs(for: item).first.flatMap { held[$0] }) || changed
            } else if TimerDisplay(kind: item.spec.kind, run: item.run, at: now()).phase == .finished {
                activities.end(timerID: item.uuid)
            }
        }
        if changed { commit() }
        endOrphanedActivities()
    }

    /// A Lock Screen card can outlive its timer, if the app stops before it can clear it.
    private func endOrphanedActivities() {
        let running = Set(items().filter { $0.run.startedAt != nil || $0.run.isPaused }.map(\.uuid))
        for id in activities.activeTimerIDs() where !running.contains(id) {
            activities.end(timerID: id)
        }
    }

    /// True if the timer had to change. Each case is something done from iOS's own screens.
    private func catchUp(_ item: TimerItem, alarm: ExistingAlarm?) -> Bool {
        guard let alarm else {
            end(item)
            return true
        }
        if let clock = alarm.clock, case .countdown(let duration) = item.spec.kind,
           let run = run(following: clock, duration: duration, runID: item.run.runID) {
            guard !Self.matches(run, item.run, duration: duration) else { return false }
            item.run = run
            return true
        }
        // Without AlarmKit's clock, the best guess is that whatever changed happened just now.
        let isOver = TimerDisplay(kind: item.spec.kind, run: item.run, at: now()).phase == .finished
        switch alarm.state {
        case .countingDown where isOver:
            // Repeat was pressed: the same alarm has gone round again.
            item.run = TimerRunState(runID: item.run.runID, startedAt: now())
            return true
        case .countingDown where item.run.isPaused:
            item.run = item.run.resumed(at: now())
            return true
        case .paused where item.run.isRunning:
            item.run = item.run.paused(at: now())
            return true
        default:
            return false
        }
    }

    /// The run that ends when AlarmKit's countdown does. Nil for a countdown that has already ended, which is a card
    /// that hasn't caught up with a Repeat yet.
    private func run(following clock: ExistingAlarm.Clock, duration: TimeInterval, runID: Int) -> TimerRunState? {
        switch clock {
        case .countingDown(let start, let end):
            guard end > now() else { return nil }
            return TimerRunState(runID: runID, startedAt: start, accumulated: max(0, duration - end.timeIntervalSince(start)))
        case .paused(let remaining):
            let elapsed = duration - remaining
            // A run with nothing banked would read as stopped rather than paused.
            guard elapsed > 0 else { return nil }
            return TimerRunState(runID: runID, accumulated: elapsed)
        }
    }

    /// Whether two runs agree to within a second, which is as close as the two clocks are kept.
    private static func matches(_ one: TimerRunState, _ other: TimerRunState, duration: TimeInterval) -> Bool {
        switch (one.startedAt, other.startedAt) {
        case (let first?, let second?):
            let firstEnd = first.addingTimeInterval(duration - one.accumulated)
            let secondEnd = second.addingTimeInterval(duration - other.accumulated)
            return abs(firstEnd.timeIntervalSince(secondEnd)) < 1
        case (nil, nil):
            return abs(one.accumulated - other.accumulated) < 1
        default:
            return false
        }
    }

    // MARK: Alarms

    /// AlarmKit draws its own countdown and can pause it. Everything else is a set of alarms at fixed times, which
    /// the app has to remake around a pause.
    private func usesAlarmCountdown(_ item: TimerItem) -> Bool {
        guard item.runUsesAlarms, case .countdown = item.spec.kind else { return false }
        return true
    }

    private func alarmIDs(for item: TimerItem) -> [UUID] {
        let count = if case .queue(let steps) = item.spec.kind { steps.count } else { 1 }
        return (0..<count).map { alarmID(timer: item.uuid, run: item.run.runID, index: $0) }
    }

    private func alarmID(timer: UUID, run: Int, index: Int) -> UUID {
        StableID.uuid("timer.\(timer.uuidString).\(run).\(index)")
    }

    /// Settles how this run will alert, and remembers it: going by today's permission later could make a timer look
    /// finished because it has no alarm, when it never had one. If AlarmKit refuses, notifications take over.
    private func scheduleAlarms(for item: TimerItem) async {
        item.runUsesAlarms = item.spec.alertStyle == .alarm && alarms.access == .allowed
        guard item.runUsesAlarms else { return }
        scheduling.insert(item.uuid)
        defer { scheduling.remove(item.uuid) }
        do {
            for request in alarmRequests(for: item) {
                try await alarms.schedule(request)
            }
        } catch {
            removeAlarms(for: item)
            item.runUsesAlarms = false
        }
    }

    private func removeAlarms(for item: TimerItem) {
        let held = Dictionary(alarms.alarms().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in alarmIDs(for: item) {
            guard let alarm = held[id] else { continue }
            if !alarm.isWaiting { alarms.stop(id) }
            alarms.cancel(id)
        }
    }

    private func alarmRequests(for item: TimerItem) -> [AlarmRequest] {
        let spec = item.spec
        let run = item.run
        // The planner already knows what to say at the end of each step, and when.
        let plan = AlertPlanner.plan(PlannerInput(
            timers: [TimerEntry(spec: spec, run: run)], now: now(), calendar: calendar(),
            budget: PlannerBudget(notifications: .max)))
        if case .countdown(let duration) = spec.kind {
            guard let alert = plan.alerts.first else { return [] }
            return [AlarmRequest(
                id: alarmID(timer: spec.id, run: run.runID, index: 0), timerID: spec.id, title: alert.body,
                countdownTitle: alert.title, when: .countdown(max(1, duration - run.accumulated)),
                button: .repeat(duration), soundID: alert.soundID)]
        }
        return plan.alerts.compactMap { alert in
            guard case .once(let date) = alert.trigger else { return nil }
            return AlarmRequest(
                id: alarmID(timer: spec.id, run: run.runID, index: alert.index), timerID: spec.id, title: alert.body,
                countdownTitle: alert.title, when: .date(date), button: .endTimer, soundID: alert.soundID,
                stopEndsTimer: alert.id == plan.alerts.last?.id && alert.kind == .queueStep)
        }
    }

    // MARK: Live Activity

    private func refreshActivity(for item: TimerItem) {
        guard !usesAlarmCountdown(item) else {
            activities.end(timerID: item.uuid)
            return
        }
        let spec = item.spec
        activities.show(
            timerID: spec.id, title: spec.title.isEmpty ? "Timer" : spec.title, symbolName: symbolName(for: spec.kind),
            state: activityState(for: item))
    }

    private func symbolName(for kind: TimerKind) -> String {
        switch kind {
        case .countdown: "timer"
        case .countUp: "stopwatch"
        case .queue: "list.number"
        }
    }

    /// A queue shows its whole remaining length. Steps can't change on the Lock Screen while the app is asleep, and a
    /// clock stuck at zero between them would be worse than one that's right.
    private func activityState(for item: TimerItem) -> TimerActivityAttributes.ContentState {
        let kind = item.spec.kind
        let run = item.run
        let moment = now()
        // How long it runs, which is all the card has left to say once the clock has run out.
        let length = TimerMath.totalDuration(of: kind).map(TimerMath.length)
        var detail: String?
        switch kind {
        case .countdown:
            detail = length.map { "\($0) timer" }
        case .queue(let steps):
            detail = [steps.count == 1 ? "1 step" : "\(steps.count) steps", length].compactMap(\.self).joined(separator: " · ")
        case .countUp:
            break
        }

        guard let startedAt = run.startedAt else {
            let seconds = TimerMath.remaining(of: kind, run: run, at: moment) ?? run.elapsed(at: moment)
            return .init(clock: .paused(seconds: seconds), detail: detail)
        }
        let beginning = startedAt.addingTimeInterval(-run.accumulated)
        guard let total = TimerMath.totalDuration(of: kind) else {
            return .init(clock: .countingUp(from: beginning), detail: detail)
        }
        return .init(clock: .countingDown(start: beginning, end: beginning.addingTimeInterval(total)), detail: detail)
    }

    // MARK: Plumbing

    private func items() -> [TimerItem] {
        (try? context.fetch(FetchDescriptor<TimerItem>())) ?? []
    }

    private func item(id: UUID) -> TimerItem? {
        var descriptor = FetchDescriptor<TimerItem>(predicate: #Predicate { $0.uuid == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func commit() {
        try? context.save()
        onChange?()
    }
}
