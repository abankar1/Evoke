import Foundation
import Testing
@testable import ReminderCore

private func repeating(start: LocalDateTime, rule: RecurrenceRule = .daily, notes: String = "") -> ReminderSpec {
    ReminderSpec(title: "Pills", notes: notes, trigger: .time(TimeTrigger(start: start, recurrence: rule)))
}

/// Where the editor starts for a reminder: a repeating one from the repeat it's on, a one-off where it goes off now.
struct EditStartTests {
    @Test func aRepeatingReminderIsShownFromTheRepeatItsOnNotItsFirstDay() throws {
        let spec = repeating(start: local(2026, 6, 1))
        let now = at(2026, 6, 10, 12)
        let done = ReminderActions.markDone(spec, states: [], now: now, calendar: newYork)
        let start = try #require(ReminderActions.editStart(done.reminder, states: done.states, now: now, calendar: newYork))
        #expect(start.trigger.start == local(2026, 6, 11))
        #expect(start.occurrence == local(2026, 6, 11))
        #expect(start.movedTo == nil)
    }

    @Test func aDueRepeatIsWhereEditingStarts() throws {
        let spec = repeating(start: local(2026, 6, 1))
        let start = try #require(ReminderActions.editStart(spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork))
        #expect(start.trigger.start == local(2026, 6, 10))
    }

    @Test func anEndAfterSoManyTimesCountsOnlyTheOnesLeft() throws {
        // The 1st to the 10th. On the 4th, the 4th is due, and seven are left counting it.
        let spec = repeating(start: local(2026, 6, 1), rule: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(10)))
        let start = try #require(ReminderActions.editStart(spec, states: [], now: at(2026, 6, 4, 12), calendar: newYork))
        #expect(start.trigger.start == local(2026, 6, 4))
        #expect(start.trigger.recurrence?.end == .afterOccurrences(7))
        // Shown from there, it still ends on the 10th.
        let last = RecurrenceEngine.occurrences(
            start: start.trigger.start, rule: start.trigger.recurrence, calendar: newYork,
            from: at(2026, 6, 1), through: at(2026, 7, 1), limit: 100
        ).last
        #expect(last?.local == local(2026, 6, 10))
    }

    @Test func aRepeatMovedOnItsOwnIsShownAtItsSetTimeWithWhereItWent() throws {
        let spec = repeating(start: local(2026, 6, 10, 17))
        let now = at(2026, 6, 10, 14)
        let moved = try #require(ReminderActions.shifted(spec, states: [], by: .hourLater, now: now, calendar: newYork))
        let start = try #require(ReminderActions.editStart(spec, states: moved.states, now: now, calendar: newYork))
        #expect(start.trigger.start == local(2026, 6, 10, 17))
        #expect(start.movedTo == at(2026, 6, 10, 18))
    }

    @Test func aOneOffIsShownWhereItGoesOffNow() throws {
        let spec = ReminderSpec(title: "Call", trigger: .time(TimeTrigger(start: local(2026, 6, 10, 17))))
        let now = at(2026, 6, 10, 14)
        #expect(ReminderActions.editStart(spec, states: [], now: now, calendar: newYork) == nil)
        let moved = try #require(ReminderActions.shifted(spec, states: [], by: .hourLater, now: now, calendar: newYork))
        let start = try #require(ReminderActions.editStart(spec, states: moved.states, now: now, calendar: newYork))
        #expect(start.trigger.start == local(2026, 6, 10, 18))
        #expect(start.occurrence == nil)
    }

    @Test func aFinishedReminderIsShownAsItsStored() {
        var spec = repeating(start: local(2026, 6, 1))
        spec.isCompleted = true
        #expect(ReminderActions.editStart(spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork) == nil)
    }
}

/// Done on a repeat clears its checklist for the next one.
struct DoneUntickTests {
    private let ticked = "- [x] Vitamin D\n- [ ] Omega-3"
    private let unticked = "- [ ] Vitamin D\n- [ ] Omega-3"

    @Test func doneOnARepeatStartsTheChecklistAfresh() {
        let spec = repeating(start: local(2026, 6, 1), notes: ticked)
        let change = ReminderActions.markDone(spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(change.reminder.notes == unticked)
    }

    @Test func doneOnTheLastRepeatKeepsItsTicks() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(3))
        let spec = repeating(start: local(2026, 6, 1), rule: rule, notes: ticked)
        let change = ReminderActions.markDone(spec, states: [], now: at(2026, 6, 3, 12), calendar: newYork)
        #expect(change.reminder.isCompleted)
        #expect(change.reminder.notes == ticked)
    }

    @Test func doneOnAOneOffKeepsItsTicks() {
        let spec = ReminderSpec(title: "Shop", notes: ticked, trigger: .time(TimeTrigger(start: local(2026, 6, 10))))
        #expect(ReminderActions.markDone(spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork).reminder.notes == ticked)
    }

    @Test func doneOnAnOlderRepeatLeavesTheCurrentOnesTicks() {
        // Yesterday's, done late from its notification, while today's is the one being ticked.
        let spec = repeating(start: local(2026, 6, 1), notes: ticked)
        let change = ReminderActions.markDone(
            spec, states: [], occurrence: local(2026, 6, 9), now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(change.reminder.notes == ticked)
    }

    @Test func untickingKeepsTheRestOfTheNotesAsWritten() {
        #expect(NotesChecklist.unticked("Buy:\n  * [x] Milk\n- [ ] Tea") == "Buy:\n  * [ ] Milk\n- [ ] Tea")
        #expect(NotesChecklist.unticked("Plain notes") == "Plain notes")
    }
}
