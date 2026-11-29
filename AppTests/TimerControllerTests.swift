import Foundation
import EvokeCore
import SwiftData
import Testing
@testable import Evoke

/// Stands in for ActivityKit, so nothing lands on a Lock Screen.
@MainActor
final class FakeActivities: TimerActivityClient {
    var shown: [UUID: TimerActivityAttributes.ContentState] = [:]
    var titles: [UUID: String] = [:]

    func activeTimerIDs() -> [UUID] { Array(shown.keys) }

    func show(timerID: UUID, title: String, symbolName: String, state: TimerActivityAttributes.ContentState) {
        shown[timerID] = state
        titles[timerID] = title
    }

    func end(timerID: UUID) {
        shown[timerID] = nil
    }
}

@MainActor
private final class Clock {
    var date: Date
    init(_ date: Date) { self.date = date }
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
struct TimerControllerTests {
    let container: ModelContainer
    let alarms = FakeAlarms()
    let activities = FakeActivities()
    private let clock: Clock
    let timers: TimerController

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        let clock = Clock(Date(timeIntervalSinceReferenceDate: 900_000_000))
        self.clock = clock
        timers = TimerController(
            context: container.mainContext, alarms: alarms, activities: activities, now: { clock.date })
    }

    private func item(_ id: UUID) -> TimerItem? {
        (try? container.mainContext.fetch(FetchDescriptor<TimerItem>()))?.first { $0.uuid == id }
    }

    private func allItems() -> [TimerItem] {
        (try? container.mainContext.fetch(FetchDescriptor<TimerItem>())) ?? []
    }

    private func spec(_ kind: TimerKind, style: AlertStyle = .alarm, message: String = "") -> TimerSpec {
        let spec = TimerSpec(title: "Eggs", message: message, kind: kind, alertStyle: style)
        timers.save(spec)
        return spec
    }

    private var steps: [TimerStep] {
        [TimerStep(label: "Warm up", duration: 60), TimerStep(label: "Run", duration: 120), TimerStep(label: "Rest", duration: 30)]
    }

    // MARK: Countdown with AlarmKit

    @Test func anAlarmCountdownIsOneAlarmAndAlarmKitDrawsIt() async throws {
        let timer = spec(.countdown(duration: 300), message: "Eggs are ready")
        await timers.start(id: timer.id)
        let request = try #require(alarms.requests.values.first)
        #expect(alarms.requests.count == 1)
        #expect(request.when == .countdown(300))
        #expect(request.button == .repeat(300))
        #expect(request.title == "Eggs are ready · 5 min timer")
        #expect(request.countdownTitle == "Eggs")
        #expect(activities.shown.isEmpty)
        #expect(timers.notificationEntries().isEmpty)
    }

    @Test func pauseAndResumeUseTheSameAlarm() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(100)
        await timers.pause(id: timer.id)
        #expect(alarms.held[id]?.state == .paused)
        #expect(item(timer.id)?.run.isPaused == true)
        #expect(item(timer.id)?.run.accumulated == 100)
        clock.advance(1_000)
        await timers.resume(id: timer.id)
        #expect(alarms.held[id]?.state == .countingDown)
        #expect(item(timer.id)?.run.isRunning == true)
        #expect(alarms.cancelled.isEmpty)
    }

    @Test func stoppingRemovesTheAlarmAndResetsTheTimer() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        timers.stop(id: timer.id)
        #expect(alarms.held.isEmpty)
        #expect(item(timer.id)?.run.startedAt == nil)
        #expect(item(timer.id)?.run.isPaused == false)
    }

    @Test func restartingReplacesTheAlarm() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let first = try #require(alarms.held.keys.first)
        clock.advance(10)
        await timers.start(id: timer.id)
        #expect(alarms.held.count == 1)
        #expect(alarms.held[first] == nil)
    }

    // MARK: Catching up with iOS

    @Test func stoppedFromIOSsOwnScreenTheTimerStops() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        alarms.held.removeAll()
        timers.sync()
        #expect(item(timer.id)?.run.startedAt == nil)
    }

    @Test func pausedFromIOSsOwnScreenTheTimerPauses() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(40)
        alarms.held[id]?.state = .paused
        timers.sync()
        #expect(item(timer.id)?.run.isPaused == true)
    }

    @Test func resumedFromIOSsOwnScreenTheTimerResumes() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(10)
        await timers.pause(id: timer.id)
        alarms.held[id]?.state = .countingDown
        timers.sync()
        #expect(item(timer.id)?.run.isRunning == true)
    }

    @Test func repeatPressedOnTheRingingScreenRestartsTheClock() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(301)
        alarms.held[id]?.state = .countingDown
        timers.sync()
        let run = try #require(item(timer.id)?.run)
        #expect(run.startedAt == clock.date)
        #expect(TimerDisplay(kind: .countdown(duration: 300), run: run, at: clock.date).seconds == 300)
        #expect(alarms.held[id] != nil)
    }

    @Test func repeatPressedWhileTheAppSleptFollowsAlarmKitsClock() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        let started = clock.date
        // It rang at 5:00 and Repeat was pressed at 5:10, but the app only wakes at 8:00.
        clock.advance(480)
        alarms.held[id]?.state = .countingDown
        alarms.held[id]?.clock = .countingDown(start: started.addingTimeInterval(310), end: started.addingTimeInterval(610))
        timers.sync()
        let run = try #require(item(timer.id)?.run)
        #expect(TimerDisplay(kind: .countdown(duration: 300), run: run, at: clock.date).seconds == 130)
    }

    @Test func repeatPressedAgainBeforeTheAppsClockRanOutStillCatchesUp() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        let started = clock.date
        // AlarmKit restarted a minute before the app thought the run would end.
        clock.advance(240)
        alarms.held[id]?.clock = .countingDown(start: clock.date, end: clock.date.addingTimeInterval(300))
        timers.sync()
        let run = try #require(item(timer.id)?.run)
        #expect(TimerDisplay(kind: .countdown(duration: 300), run: run, at: clock.date).seconds == 300)
        #expect(run.startedAt != started)
    }

    @Test func pausedWhileTheAppSleptKeepsAlarmKitsTimeLeft() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(200)
        alarms.held[id]?.state = .paused
        alarms.held[id]?.clock = .paused(remaining: 260)
        timers.sync()
        let run = try #require(item(timer.id)?.run)
        #expect(run.isPaused)
        #expect(run.accumulated == 40)
    }

    @Test func aRingingAlarmLeavesTheTimerFinishedUntilItsStopped() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        let id = try #require(alarms.held.keys.first)
        clock.advance(301)
        alarms.held[id]?.state = .ringing
        timers.sync()
        #expect(item(timer.id)?.run.startedAt != nil)
    }

    // MARK: Queues and count-ups

    @Test func aQueueIsOneAlarmPerStepPlusALiveActivity() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        let dates = alarms.requests.values.compactMap { request -> Date? in
            if case .date(let date) = request.when { return date }
            return nil
        }
        #expect(dates.sorted() == [60, 180, 210].map { clock.date.addingTimeInterval($0) })
        #expect(alarms.requests.values.allSatisfy { $0.button == .endTimer && $0.timerID == timer.id })
        #expect(activities.shown[timer.id]?.detail == "3 steps · 3 min 30 sec")
    }

    @Test func aNotificationCountdownsCardSaysHowLongItRuns() async throws {
        let timer = spec(.countdown(duration: 300), style: .notification)
        await timers.start(id: timer.id)
        #expect(activities.shown[timer.id]?.detail == "5 min timer")
    }

    @Test func onlyAQueuesLastAlarmEndsItWhenStopped() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        let enders = alarms.requests.values.filter(\.stopEndsTimer)
        #expect(enders.count == 1)
        #expect(enders.first?.when == .date(clock.date.addingTimeInterval(210)))
    }

    @Test func aCountUpTargetDoesntEndTheTimerWhenStopped() async throws {
        let timer = spec(.countUp(target: 90))
        await timers.start(id: timer.id)
        #expect(alarms.requests.values.first?.stopEndsTimer == false)
    }

    @Test func aQueueAlarmSaysWhatsNext() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        #expect(alarms.requests.values.contains { $0.title == "Warm up done. Next: Run (2:00)" })
    }

    @Test func pausingAQueueTakesItsAlarmsAwayAndResumingMovesThem() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        clock.advance(30)
        await timers.pause(id: timer.id)
        #expect(alarms.held.isEmpty)
        clock.advance(500)
        await timers.resume(id: timer.id)
        let dates = alarms.requests.values.compactMap { request -> Date? in
            if case .date(let date) = request.when { return date }
            return nil
        }
        // 30 seconds of the first step had gone, so its end is 30 seconds away.
        #expect(dates.sorted() == [30, 150, 180].map { clock.date.addingTimeInterval($0) })
    }

    @Test func aQueuesLiveActivityCountsDownItsWholeLength() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        let start = clock.date
        #expect(activities.shown[timer.id]?.clock == .countingDown(start: start, end: start.addingTimeInterval(210)))
    }

    @Test func aPausedActivityFreezes() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        clock.advance(10)
        await timers.pause(id: timer.id)
        #expect(activities.shown[timer.id]?.clock == .paused(seconds: 200))
    }

    @Test func aCountUpCountsUpOnTheLockScreen() async throws {
        let timer = spec(.countUp(target: nil))
        let start = clock.date
        await timers.start(id: timer.id)
        #expect(activities.shown[timer.id]?.clock == .countingUp(from: start))
        #expect(alarms.requests.isEmpty)
    }

    @Test func aCountUpResumedAfterAPauseKeepsItsTime() async throws {
        let timer = spec(.countUp(target: nil))
        await timers.start(id: timer.id)
        clock.advance(50)
        await timers.pause(id: timer.id)
        clock.advance(1_000)
        await timers.resume(id: timer.id)
        #expect(activities.shown[timer.id]?.clock == .countingUp(from: clock.date.addingTimeInterval(-50)))
    }

    @Test func aCountUpTargetIsAnAlarmAtThatMoment() async throws {
        let timer = spec(.countUp(target: 90))
        await timers.start(id: timer.id)
        #expect(alarms.requests.values.first?.when == .date(clock.date.addingTimeInterval(90)))
    }

    @Test func aFinishedQueueLeavesTheLockScreen() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        clock.advance(211)
        timers.sync()
        #expect(activities.shown.isEmpty)
    }

    // MARK: Falling back

    @Test func aNotificationTimerIsLeftToThePlanner() async throws {
        let timer = spec(.countdown(duration: 300), style: .notification)
        await timers.start(id: timer.id)
        #expect(alarms.requests.isEmpty)
        #expect(timers.notificationEntries().map(\.spec.id) == [timer.id])
        #expect(activities.shown[timer.id] != nil)
    }

    @Test func deniedAlarmsFallBackToNotifications() async throws {
        alarms.access = .denied
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        #expect(alarms.requests.isEmpty)
        #expect(timers.notificationEntries().map(\.spec.id) == [timer.id])
    }

    /// iOS before 26.1 has no alarms, so a timer set to ring as one runs on notifications, and nothing is asked.
    @Test func withoutAlarmsInIOSATimerRunsOnNotifications() async throws {
        alarms.access = .unavailable
        alarms.accessAfterAsking = .allowed
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        #expect(alarms.askCount == 0)
        #expect(alarms.requests.isEmpty)
        #expect(timers.notificationEntries().map(\.spec.id) == [timer.id])
    }

    @Test func aRefusedAlarmFallsBackAndLeavesNothingBehind() async throws {
        alarms.refusesEverything = true
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        #expect(alarms.held.isEmpty)
        #expect(timers.notificationEntries().map(\.spec.id) == [timer.id])
        #expect(activities.shown[timer.id] != nil)
    }

    @Test func aLockScreenCardWithNoTimerBehindItIsCleared() async throws {
        let orphan = UUID()
        activities.shown[orphan] = .init(clock: .paused(seconds: 5), detail: nil)
        let timer = spec(.countUp(target: nil))
        await timers.start(id: timer.id)
        timers.sync()
        #expect(activities.shown[orphan] == nil)
        #expect(activities.shown[timer.id] != nil)
    }

    @Test func aFinishedTimerCantBePaused() async throws {
        let timer = spec(.countdown(duration: 300), style: .notification)
        await timers.start(id: timer.id)
        clock.advance(301)
        await timers.pause(id: timer.id)
        #expect(item(timer.id)?.run.isRunning == true)
    }

    @Test func theLockScreenIsToldWhenATimerRunsOut() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        #expect(activities.shown[timer.id]?.endDate == clock.date.addingTimeInterval(210))
        clock.advance(10)
        await timers.pause(id: timer.id)
        #expect(activities.shown[timer.id]?.endDate == nil)
    }

    @Test func aRefusedTimerStaysOnNotificationsAfterARelaunch() async throws {
        alarms.refusesEverything = true
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        alarms.refusesEverything = false
        let relaunched = TimerController(
            context: container.mainContext, alarms: alarms, activities: activities, now: { [clock] in clock.date })
        relaunched.sync()
        #expect(item(timer.id)?.run.isRunning == true)
        #expect(relaunched.notificationEntries().map(\.spec.id) == [timer.id])
    }

    @Test func allowingAlarmsMidRunDoesntEndANotificationTimer() async throws {
        alarms.access = .denied
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        alarms.access = .allowed
        timers.sync()
        #expect(item(timer.id)?.run.isRunning == true)
        #expect(timers.notificationEntries().map(\.spec.id) == [timer.id])
    }

    @Test func aHugeQueueSetsAnAlarmForEveryStep() async throws {
        let many = (1...70).map { TimerStep(label: "Step \($0)", duration: 10) }
        let timer = spec(.queue(steps: many))
        await timers.start(id: timer.id)
        #expect(alarms.requests.count == 70)
    }

    @Test func aRefusedTimerTriesAlarmsAgainNextRun() async throws {
        alarms.refusesEverything = true
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        alarms.refusesEverything = false
        timers.stop(id: timer.id)
        await timers.start(id: timer.id)
        #expect(alarms.requests.count == 1)
        #expect(timers.notificationEntries().isEmpty)
    }

    @Test func aPausedTimerHasNothingToAlertAbout() async throws {
        let timer = spec(.countdown(duration: 300), style: .notification)
        await timers.start(id: timer.id)
        await timers.pause(id: timer.id)
        #expect(timers.notificationEntries().isEmpty)
    }

    @Test func permissionIsAskedWhenTheFirstAlarmTimerStarts() async throws {
        alarms.access = .notDetermined
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        #expect(alarms.askCount == 1)
        #expect(alarms.requests.count == 1)
    }

    // MARK: Quick timers

    @Test func aQuickTimerStartsAtOnceAndGoesAwayWhenStopped() async throws {
        await timers.startQuick(duration: 90, message: "Done")
        let item = try #require(allItems().first)
        #expect(item.isQuick)
        #expect(item.run.isRunning)
        timers.stop(id: item.uuid)
        #expect(allItems().isEmpty)
    }

    @Test func aQuickTimerStoppedFromIOSGoesAwayToo() async throws {
        await timers.startQuick(duration: 90, message: "")
        alarms.held.removeAll()
        timers.sync()
        #expect(allItems().isEmpty)
    }

    @Test func quickDurationsAreKeptInRange() async throws {
        await timers.startQuick(duration: 5_000_000, message: "")
        #expect(allItems().first?.spec.kind == .countdown(duration: TimerMath.maximumDuration))
    }

    @Test func aSavedTimerStaysAfterStopping() async throws {
        let timer = spec(.countdown(duration: 300))
        await timers.start(id: timer.id)
        timers.stop(id: timer.id)
        #expect(allItems().count == 1)
    }

    @Test func deletingARunningTimerClearsEverything() async throws {
        let timer = spec(.queue(steps: steps))
        await timers.start(id: timer.id)
        timers.delete(id: timer.id)
        #expect(allItems().isEmpty)
        #expect(alarms.held.isEmpty)
        #expect(activities.shown.isEmpty)
    }

    @Test func everyChangeTellsTheScheduler() async throws {
        var count = 0
        timers.onChange = { count += 1 }
        let timer = spec(.countdown(duration: 300), style: .notification)
        await timers.start(id: timer.id)
        clock.advance(10)
        await timers.pause(id: timer.id)
        await timers.resume(id: timer.id)
        timers.stop(id: timer.id)
        #expect(count == 5)
    }

    @Test func buttonsOnTheLockScreenReachTheTimer() async throws {
        let timer = spec(.countdown(duration: 300))
        var settled = 0
        timers.settle = { settled += 1 }
        timers.activate()
        await timers.start(id: timer.id)
        clock.advance(10)
        await TimerControlAction.handler?(timer.id, .pause)
        #expect(item(timer.id)?.run.isPaused == true)
        await TimerControlAction.handler?(timer.id, .resume)
        #expect(item(timer.id)?.run.isRunning == true)
        await TimerControlAction.handler?(timer.id, .stop)
        #expect(item(timer.id)?.run.startedAt == nil)
        // Each press waits for the notification schedule, or iOS could suspend the app with it half done.
        #expect(settled == 3)
    }
}

struct TimerDraftTests {
    @Test(arguments: [
        TimerKind.countdown(duration: 90), .countUp(target: nil), .countUp(target: 120),
        .queue(steps: [TimerStep(label: "A", duration: 30)]),
    ])
    func anUntouchedTimerComesBackIdentical(kind: TimerKind) {
        let spec = TimerSpec(title: "Eggs", message: "Ready", kind: kind, soundID: "bell-classic", alertStyle: .notification)
        #expect(TimerDraft(spec: spec).applied(to: spec) == spec)
    }

    @Test func switchingKindKeepsWhatWasEntered() {
        var draft = TimerDraft(spec: TimerSpec(title: "Eggs", kind: .countdown(duration: 90)))
        draft.kind = .countUp
        draft.kind = .countdown
        #expect(draft.duration == 90)
    }

    @Test func anEmptyQueueIsntValid() {
        var draft = TimerDraft(spec: TimerSpec(title: "", kind: .queue(steps: [])))
        #expect(!draft.isValid)
        draft.steps = [TimerStep(duration: 0)]
        #expect(!draft.isValid)
        draft.steps = [TimerStep(duration: 5)]
        #expect(draft.isValid)
    }

    @Test func aZeroCountdownIsntValid() {
        var draft = TimerDraft(spec: TimerSpec(title: "", kind: .countdown(duration: 60)))
        draft.duration = 0
        #expect(!draft.isValid)
    }
}
