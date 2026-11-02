import Foundation
import Testing
@testable import ReminderCore

struct TimerTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func pauseAndResumeBankElapsedTime() {
        var run = TimerRunState.idle.started(at: start)
        #expect(run.runID == 1)
        #expect(run.isRunning)

        run = run.paused(at: start + 40)
        #expect(run.isPaused)
        #expect(!run.isRunning)
        #expect(run.elapsed(at: start + 500) == 40)

        run = run.resumed(at: start + 100)
        #expect(run.elapsed(at: start + 130) == 70)
        let countdown = TimerKind.countdown(duration: 300)
        #expect(TimerMath.remaining(of: countdown, run: run, at: start + 130) == 230)
        #expect(TimerMath.upcomingAlerts(of: countdown, run: run, at: start + 130) == [
            TimerMath.AlertTime(index: 0, date: start + 360),
        ])
    }

    @Test func pausingTwiceOrResumingARunningTimerChangesNothing() {
        let running = TimerRunState().started(at: start)
        #expect(running.resumed(at: start + 10) == running)
        let paused = running.paused(at: start + 10)
        #expect(paused.paused(at: start + 20) == paused)
    }

    @Test func restartBeginsANewRunAndResetClears() {
        let run = TimerRunState().started(at: start).paused(at: start + 10)
        let restarted = run.started(at: start + 20)
        #expect(restarted.runID == 2)
        #expect(restarted.elapsed(at: start + 20) == 0)
        let reset = run.reset()
        #expect(reset.runID == 1)
        #expect(!reset.isRunning)
        #expect(!reset.isPaused)
    }

    @Test func aFinishedCountdownHasNothingLeft() {
        let run = TimerRunState().started(at: start)
        let countdown = TimerKind.countdown(duration: 60)
        #expect(TimerMath.remaining(of: countdown, run: run, at: start + 90) == 0)
        #expect(TimerMath.upcomingAlerts(of: countdown, run: run, at: start + 90).isEmpty)
    }

    @Test func aCountUpHasNoRemainingTime() {
        let run = TimerRunState().started(at: start)
        #expect(TimerMath.remaining(of: .countUp(target: nil), run: run, at: start + 5) == nil)
        #expect(TimerMath.upcomingAlerts(of: .countUp(target: nil), run: run, at: start + 5).isEmpty)
    }

    @Test func queuePositionsWalkThroughTheSteps() {
        let steps = [TimerStep(duration: 30), TimerStep(duration: 60), TimerStep(duration: 90)]
        let first = TimerMath.queuePosition(of: steps, elapsed: 10)
        #expect(first.stepIndex == 0)
        #expect(first.stepRemaining == 20)
        let boundary = TimerMath.queuePosition(of: steps, elapsed: 30)
        #expect(boundary.stepIndex == 1)
        #expect(boundary.stepElapsed == 0)
        let last = TimerMath.queuePosition(of: steps, elapsed: 100)
        #expect(last.stepIndex == 2)
        #expect(last.stepElapsed == 10)
        #expect(last.stepRemaining == 80)
        #expect(!last.isFinished)
        let finished = TimerMath.queuePosition(of: steps, elapsed: 200)
        #expect(finished.isFinished)
        #expect(finished.stepIndex == 2)
        #expect(finished.stepRemaining == 0)
    }

    @Test func pausingAQueueMovesEveryRemainingStep() {
        let queue = TimerKind.queue(steps: [TimerStep(duration: 30), TimerStep(duration: 60), TimerStep(duration: 90)])
        let run = TimerRunState().started(at: start).paused(at: start + 45)
        #expect(TimerMath.upcomingAlerts(of: queue, run: run, at: start + 45).isEmpty)
        // 45 s in, with 45 s of step two left when resumed 100 s later.
        let resumed = run.resumed(at: start + 145)
        #expect(TimerMath.upcomingAlerts(of: queue, run: resumed, at: start + 145) == [
            TimerMath.AlertTime(index: 1, date: start + 190),
            TimerMath.AlertTime(index: 2, date: start + 280),
        ])
    }

    @Test func totalDurationAddsUpQueues() {
        #expect(TimerMath.totalDuration(of: .queue(steps: [TimerStep(duration: 30), TimerStep(duration: 60)])) == 90)
        #expect(TimerMath.totalDuration(of: .queue(steps: [])) == 0)
    }

    @Test func aQueueWithNoStepsIsAlreadyFinished() {
        #expect(TimerMath.queuePosition(of: [], elapsed: 0).isFinished)
    }

    @Test func durationsStayBetweenOneSecondAnd999Hours() {
        #expect(TimerMath.clampedDuration(0) == 1)
        #expect(TimerMath.clampedDuration(90.4) == 90)
        #expect(TimerMath.clampedDuration(3_596_400) == 3_596_400)
        #expect(TimerMath.clampedDuration(5_000_000) == 3_596_400)
    }

    @Test func clockFormatting() {
        #expect(TimerMath.clock(0) == "0:00")
        #expect(TimerMath.clock(65) == "1:05")
        #expect(TimerMath.clock(3_723) == "1:02:03")
        #expect(TimerMath.clock(3_596_400) == "999:00:00")
        #expect(TimerMath.clock(-5) == "0:00")
    }

    @Test func lengthsInWords() {
        #expect(TimerMath.length(5) == "5 sec")
        #expect(TimerMath.length(90) == "1 min 30 sec")
        #expect(TimerMath.length(600) == "10 min")
        #expect(TimerMath.length(3_900) == "1 hr 5 min")
        #expect(TimerMath.length(3_605) == "1 hr 5 sec")
        #expect(TimerMath.length(3_596_400) == "999 hr")
        #expect(TimerMath.length(0) == "0 sec")
    }

    @Test func theDefaultQuickTimersLeaveRoomForMore() {
        #expect(QuickTimerPreset.defaults.map(\.name) == ["Tea", "Eggs", "Pasta", "Pizza", "Nap", "Laundry"])
        #expect(QuickTimerPreset.defaults.count < QuickTimerPreset.limit)
        #expect(Set(QuickTimerPreset.defaults.map(\.id)).count == QuickTimerPreset.defaults.count)
    }

    @Test func savingAQuickTimerReplacesItOrAddsItUpToTheLimit() {
        var tea = QuickTimerPreset.defaults[0]
        tea.name = "Green tea"
        let changed = QuickTimerPreset.saving(tea, in: QuickTimerPreset.defaults)
        #expect(changed.first?.name == "Green tea")
        #expect(changed.count == QuickTimerPreset.defaults.count)

        let full = QuickTimerPreset.saving(QuickTimerPreset(name: "Bread", duration: 30), in: changed)
        #expect(full.count == QuickTimerPreset.limit)
        #expect(full.last?.name == "Bread")
        #expect(QuickTimerPreset.saving(QuickTimerPreset(name: "Rice", duration: 900), in: full) == full)
    }

    @Test func timesUpSaysHowLongWhenThereIsALength() {
        #expect(TimerMath.timesUp(.countdown(duration: 300)) == "Time's up · 5 min timer")
        #expect(TimerMath.timesUp(.queue(steps: [TimerStep(duration: 60), TimerStep(duration: 30)])) == "Time's up · 1 min 30 sec timer")
        #expect(TimerMath.timesUp(.countUp(target: nil)) == "Time's up")
    }
}

struct TimerDisplayTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)
    private func started() -> TimerRunState { TimerRunState().started(at: start) }

    @Test func anIdleCountdownShowsItsFullLength() {
        let display = TimerDisplay(kind: .countdown(duration: 300), run: .idle, at: start)
        #expect(display.phase == .idle)
        #expect(display.seconds == 300)
        #expect(display.progress == 0)
    }

    @Test func aRunningCountdownCountsDown() {
        let display = TimerDisplay(kind: .countdown(duration: 300), run: started(), at: start.addingTimeInterval(60))
        #expect(display.phase == .running)
        #expect(display.seconds == 240)
        #expect(display.progress == 0.2)
    }

    @Test func aPausedCountdownHolds() {
        let run = started().paused(at: start.addingTimeInterval(60))
        let display = TimerDisplay(kind: .countdown(duration: 300), run: run, at: start.addingTimeInterval(500))
        #expect(display.phase == .paused)
        #expect(display.seconds == 240)
    }

    @Test func aCountdownPastItsEndIsFinishedAtZero() {
        let display = TimerDisplay(kind: .countdown(duration: 300), run: started(), at: start.addingTimeInterval(301))
        #expect(display.phase == .finished)
        #expect(display.seconds == 0)
        #expect(display.progress == 1)
    }

    @Test func aCountUpCountsUpAndNeverFinishes() {
        let display = TimerDisplay(kind: .countUp(target: nil), run: started(), at: start.addingTimeInterval(9_000))
        #expect(display.phase == .running)
        #expect(display.seconds == 9_000)
        #expect(display.progress == nil)
    }

    @Test func aCountUpShowsProgressToItsTargetAndKeepsGoing() {
        let halfway = TimerDisplay(kind: .countUp(target: 100), run: started(), at: start.addingTimeInterval(50))
        #expect(halfway.progress == 0.5)
        let past = TimerDisplay(kind: .countUp(target: 100), run: started(), at: start.addingTimeInterval(150))
        #expect(past.progress == 1)
        #expect(past.phase == .running)
        #expect(past.seconds == 150)
    }

    @Test func anIdleQueueShowsItsTotalWithNoStep() {
        let steps = [TimerStep(label: "Warm up", duration: 60), TimerStep(duration: 120)]
        let display = TimerDisplay(kind: .queue(steps: steps), run: .idle, at: start)
        #expect(display.seconds == 180)
        #expect(display.stepIndex == nil)
    }

    @Test func aRunningQueueShowsTheCurrentStep() {
        let steps = [TimerStep(label: "Warm up", duration: 60), TimerStep(duration: 120)]
        let first = TimerDisplay(kind: .queue(steps: steps), run: started(), at: start.addingTimeInterval(10))
        #expect(first.stepIndex == 0)
        #expect(first.stepLabel == "Warm up")
        #expect(first.seconds == 50)
        let second = TimerDisplay(kind: .queue(steps: steps), run: started(), at: start.addingTimeInterval(70))
        #expect(second.stepIndex == 1)
        #expect(second.stepLabel == "Step 2")
        #expect(second.seconds == 110)
    }

    @Test func aFinishedQueueHasNoStep() {
        let steps = [TimerStep(duration: 60)]
        let display = TimerDisplay(kind: .queue(steps: steps), run: started(), at: start.addingTimeInterval(61))
        #expect(display.phase == .finished)
        #expect(display.stepIndex == nil)
        #expect(display.seconds == 0)
    }
}
