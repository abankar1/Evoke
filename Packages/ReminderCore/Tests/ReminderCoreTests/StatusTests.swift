import Foundation
import Testing
@testable import ReminderCore

private func reminder(
    _ title: String = "Tea", start: LocalDateTime, rule: RecurrenceRule? = nil, category: UUID? = nil,
    notes: String = "", createdAt: Date = Date(timeIntervalSince1970: 0)
) -> ReminderSpec {
    ReminderSpec(
        title: title, notes: notes, categoryID: category, trigger: .time(TimeTrigger(start: start, recurrence: rule)),
        createdAt: createdAt)
}

struct LatestOccurrenceTests {
    @Test func aOneOffHasNoLatestBeforeItsTime() {
        #expect(RecurrenceEngine.latest(start: local(2026, 6, 10), rule: nil, calendar: newYork, onOrBefore: at(2026, 6, 9)) == nil)
    }

    @Test func aOneOffIsItsOwnLatestAfterwards() {
        let latest = RecurrenceEngine.latest(start: local(2026, 6, 10), rule: nil, calendar: newYork, onOrBefore: at(2026, 7, 1))
        #expect(latest?.local == local(2026, 6, 10))
    }

    @Test func anOccurrenceAtExactlyThatMomentCounts() {
        let latest = RecurrenceEngine.latest(start: local(2026, 6, 10), rule: .daily, calendar: newYork, onOrBefore: at(2026, 6, 12))
        #expect(latest?.local == local(2026, 6, 12))
    }

    @Test func dailyGivesThePreviousDayBeforeTheTime() {
        let latest = RecurrenceEngine.latest(start: local(2026, 6, 10), rule: .daily, calendar: newYork, onOrBefore: at(2026, 6, 12, 8))
        #expect(latest?.local == local(2026, 6, 11))
        #expect(latest?.index == 1)
    }

    @Test func aFrequentRuleIsExact() {
        let rule = RecurrenceRule(.minutes(interval: 7))
        let latest = RecurrenceEngine.latest(start: local(2020, 1, 1), rule: rule, calendar: newYork, onOrBefore: at(2026, 6, 12, 8, 3))
        let next = RecurrenceEngine.next(start: local(2020, 1, 1), rule: rule, calendar: newYork, onOrAfter: at(2026, 6, 12, 8, 3))
        #expect(latest.map { $0.index + 1 } == next?.index)
    }

    @Test func aRareRuleIsFoundFarBack() {
        let rule = RecurrenceRule(.years(interval: 20))
        let latest = RecurrenceEngine.latest(start: local(2001, 3, 4), rule: rule, calendar: newYork, onOrBefore: at(2036, 1, 1))
        #expect(latest?.local == local(2021, 3, 4))
    }

    @Test func aFinishedSeriesEndsOnItsLastOccurrence() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(3))
        let latest = RecurrenceEngine.latest(start: local(2020, 6, 10), rule: rule, calendar: newYork, onOrBefore: at(2026, 6, 12))
        #expect(latest?.local == local(2020, 6, 12))
    }
}

struct ReminderStatusTests {
    @Test func aReminderWithNoTriggerHasNoDate() {
        let status = ReminderTimeline.status(of: ReminderSpec(title: "Tea"), states: [], now: at(2026, 6, 10), calendar: newYork)
        #expect(status.section == .noDate)
    }

    @Test func aLocationReminderIsAlwaysUnderLocation() {
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let status = ReminderTimeline.status(
            of: ReminderSpec(title: "Tea", trigger: .location(place)), states: [], now: at(2026, 6, 10), calendar: newYork)
        #expect(status.section == .location)
    }

    @Test func aCompletedReminderIsDone() {
        var spec = reminder(start: local(2026, 6, 10))
        spec.isCompleted = true
        #expect(ReminderTimeline.status(of: spec, states: [], now: at(2026, 6, 1), calendar: newYork).section == .done)
    }

    @Test func laterTodayIsToday() {
        let spec = reminder(start: local(2026, 6, 10, 18))
        let status = ReminderTimeline.status(of: spec, states: [], now: at(2026, 6, 10, 9), calendar: newYork)
        #expect(status.section == .today)
        #expect(status.nextDate == at(2026, 6, 10, 18))
    }

    @Test func tomorrowIsUpcoming() {
        let spec = reminder(start: local(2026, 6, 11, 8))
        #expect(ReminderTimeline.status(of: spec, states: [], now: at(2026, 6, 10, 23), calendar: newYork).section == .upcoming)
    }

    @Test func aOneOffStaysDueUntilItsHandled() {
        let spec = reminder(start: local(2026, 6, 10))
        let status = ReminderTimeline.status(of: spec, states: [], now: at(2026, 9, 1), calendar: newYork)
        #expect(status.section == .due)
        #expect(status.occurrence?.local == local(2026, 6, 10))
        #expect(status.nextDate == nil)
    }

    @Test func aRepeatingReminderIsDueForItsLatestOccurrenceAndKnowsItsNext() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let status = ReminderTimeline.status(of: spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(status.section == .due)
        #expect(status.occurrence?.local == local(2026, 6, 10))
        #expect(status.nextDate == at(2026, 6, 11))
    }

    @Test func doneMovesARepeatingReminderOnToItsNextOccurrence() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let now = at(2026, 6, 10, 12)
        let change = ReminderActions.markDone(spec, states: [], now: now, calendar: newYork)
        let status = ReminderTimeline.status(of: change.reminder, states: change.states, now: now, calendar: newYork)
        #expect(!change.reminder.isCompleted)
        #expect(status.section == .upcoming)
        #expect(status.nextDate == at(2026, 6, 11))
    }

    @Test func aSnoozedReminderLeavesDueUntilTheSnoozeEnds() {
        let spec = reminder(start: local(2026, 6, 10))
        let now = at(2026, 6, 10, 9, 5)
        let until = at(2026, 6, 10, 10)
        let change = ReminderActions.snooze(spec, states: [], until: until, now: now, calendar: newYork)!
        let snoozed = ReminderTimeline.status(of: spec, states: change.states, now: now, calendar: newYork)
        #expect(snoozed.section == .today)
        #expect(snoozed.snoozedUntil == until)
        #expect(snoozed.nextDate == until)
        let back = ReminderTimeline.status(of: spec, states: change.states, now: at(2026, 6, 10, 10, 1), calendar: newYork)
        #expect(back.section == .due)
        #expect(back.snoozedUntil == nil)
    }

    @Test func aSnoozeIntoTomorrowIsUpcoming() {
        let spec = reminder(start: local(2026, 6, 10))
        let now = at(2026, 6, 10, 9, 5)
        let change = ReminderActions.snooze(spec, states: [], until: at(2026, 6, 11), now: now, calendar: newYork)!
        #expect(ReminderTimeline.status(of: spec, states: change.states, now: now, calendar: newYork).section == .upcoming)
    }

    @Test func theNextOccurrenceIsShownWhenItComesBeforeASnoozeEnds() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let now = at(2026, 6, 10, 9, 5)
        let change = ReminderActions.snooze(spec, states: [], until: at(2026, 6, 12), now: now, calendar: newYork)!
        let status = ReminderTimeline.status(of: spec, states: change.states, now: now, calendar: newYork)
        #expect(status.nextDate == at(2026, 6, 11))
        #expect(status.occurrence?.local == local(2026, 6, 11))
        #expect(status.snoozedUntil == at(2026, 6, 12))
    }

    @Test func doneEarlySkipsThatOccurrence() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let now = at(2026, 6, 10, 8)
        let first = ReminderActions.markDone(spec, states: [], now: now, calendar: newYork)
        let second = ReminderActions.markDone(spec, states: first.states, now: now, calendar: newYork)
        #expect(first.states.map(\.occurrence) == [local(2026, 6, 9)])
        #expect(second.states.map(\.occurrence) == [local(2026, 6, 10)])
        let status = ReminderTimeline.status(of: spec, states: first.states + second.states, now: now, calendar: newYork)
        #expect(status.nextDate == at(2026, 6, 11))
    }

    @Test func aStateForAnotherReminderIsIgnored() {
        let spec = reminder(start: local(2026, 6, 10))
        let other = OccurrenceState(reminderID: UUID(), occurrence: local(2026, 6, 10), doneAt: at(2026, 6, 10))
        #expect(ReminderTimeline.status(of: spec, states: [other], now: at(2026, 6, 11), calendar: newYork).section == .due)
    }

    @Test func aFinishedSeriesWithEverythingDoneIsDone() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(1))
        let spec = reminder(start: local(2026, 6, 10), rule: rule)
        let state = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 10), doneAt: at(2026, 6, 10))
        #expect(ReminderTimeline.status(of: spec, states: [state], now: at(2026, 6, 11), calendar: newYork).section == .done)
    }

    @Test func todayFollowsThePhoneWhileAPinnedReminderKeepsItsOwnClock() {
        var trigger = TimeTrigger(start: local(2026, 6, 11, 9))
        trigger.timeZoneID = "Asia/Tokyo"
        let spec = ReminderSpec(title: "Call", trigger: .time(trigger))
        // 09:00 on the 11th in Tokyo is 20:00 on the 10th in New York.
        let status = ReminderTimeline.status(of: spec, states: [], now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(status.nextDate == at(2026, 6, 10, 20))
        #expect(status.section == .today)
    }
}

struct ReminderActionsTests {
    /// Where the reminder next goes off after `shift`, applied to `states`.
    private func shifting(
        _ spec: ReminderSpec, _ shift: ReminderActions.Shift, states: [OccurrenceState] = [], now: Date
    ) -> (states: [OccurrenceState], next: Date?)? {
        guard let change = ReminderActions.shifted(spec, states: states, by: shift, now: now, calendar: newYork) else { return nil }
        let merged = states.filter { $0.occurrence != change.states[0].occurrence } + change.states
        return (merged, ReminderTimeline.status(of: spec, states: merged, now: now, calendar: newYork).nextDate)
    }

    @Test func aDueReminderMovesOnFromNowAndCantGoBack() {
        let spec = reminder(start: local(2026, 6, 10, 9))
        let now = at(2026, 6, 10, 12)
        #expect(shifting(spec, .hourLater, now: now)?.next == at(2026, 6, 10, 13))
        #expect(shifting(spec, .dayLater, now: now)?.next == at(2026, 6, 11, 12))
        #expect(shifting(spec, .hourEarlier, now: now) == nil)
        #expect(shifting(spec, .dayEarlier, now: now) == nil)
    }

    @Test func aSnoozedReminderMovesItsSnoozeEitherWay() throws {
        let spec = reminder(start: local(2026, 6, 10, 9))
        let now = at(2026, 6, 10, 12)
        let later = try #require(shifting(spec, .dayLater, now: now))
        let back = try #require(shifting(spec, .hourEarlier, states: later.states, now: now))
        #expect(back.next == at(2026, 6, 11, 11))
        #expect(back.states.first?.movedTo == nil)
    }

    @Test func anUpcomingReminderMovesEitherWayButNotIntoThePast() throws {
        let spec = reminder(start: local(2026, 6, 10, 17))
        let now = at(2026, 6, 10, 14)
        #expect(shifting(spec, .hourLater, now: now)?.next == at(2026, 6, 10, 18))
        #expect(shifting(spec, .hourEarlier, now: now)?.next == at(2026, 6, 10, 16))
        #expect(shifting(spec, .dayLater, now: now)?.next == at(2026, 6, 11, 17))
        #expect(shifting(spec, .dayEarlier, now: now) == nil)
        // Moved, then moved back, it's simply where it was.
        let later = try #require(shifting(spec, .hourLater, now: now))
        let back = try #require(shifting(spec, .hourEarlier, states: later.states, now: now))
        #expect(back.next == at(2026, 6, 10, 17))
        #expect(back.states.first?.movedTo == nil)
    }

    @Test func aReminderCanBeMovedToAnyTimeItAllows() throws {
        let daily = reminder(start: local(2026, 6, 1, 17), rule: .daily)
        let now = at(2026, 6, 10, 18)
        let range = try #require(ReminderActions.moveRange(daily, states: [], now: now, calendar: newYork))
        #expect(range.current == now)
        #expect(range.before == at(2026, 6, 11, 17))
        #expect(range.allows(at(2026, 6, 10, 21, 30), now: now))
        #expect(!range.allows(at(2026, 6, 11, 17), now: now))
        #expect(!range.allows(at(2026, 6, 10, 17, 30), now: now))
        let change = try #require(ReminderActions.moved(daily, states: [], to: at(2026, 6, 10, 21, 30), now: now, calendar: newYork))
        #expect(change.states.first?.snoozedUntil == at(2026, 6, 10, 21, 30))
        #expect(ReminderActions.moved(daily, states: [], to: at(2026, 6, 11, 17), now: now, calendar: newYork) == nil)
    }

    @Test func takingASnoozeBackPastNowMakesItDueAgain() throws {
        let spec = reminder(start: local(2026, 6, 10, 9))
        let now = at(2026, 6, 10, 12)
        let snoozed = try #require(shifting(spec, .hourLater, now: now))
        let back = try #require(shifting(spec, .hourEarlier, states: snoozed.states, now: now.addingTimeInterval(5)))
        let status = ReminderTimeline.status(of: spec, states: back.states, now: now.addingTimeInterval(5), calendar: newYork)
        #expect(status.section == .due)
        #expect(shifting(spec, .hourEarlier, states: back.states, now: now.addingTimeInterval(5)) == nil)
    }

    @Test func aRepeatingReminderCantMoveOntoItsNextOccurrence() throws {
        let daily = reminder(start: local(2026, 6, 1, 17), rule: .daily)
        let upcoming = at(2026, 6, 10, 14)
        let yesterday = [OccurrenceState(reminderID: daily.id, occurrence: local(2026, 6, 9, 17), doneAt: at(2026, 6, 9, 17))]
        #expect(shifting(daily, .dayLater, states: yesterday, now: upcoming) == nil)
        #expect(shifting(daily, .hourLater, states: yesterday, now: upcoming)?.next == at(2026, 6, 10, 18))
        let due = at(2026, 6, 10, 18)
        #expect(shifting(daily, .dayLater, now: due) == nil)
        #expect(shifting(daily, .hourLater, now: due)?.next == at(2026, 6, 10, 19))
    }

    @Test func aDueReminderMovedEarlierShowsItsNewTime() throws {
        let spec = reminder(start: local(2026, 6, 10, 17))
        let moved = try #require(shifting(spec, .hourEarlier, now: at(2026, 6, 10, 14)))
        let status = ReminderTimeline.status(of: spec, states: moved.states, now: at(2026, 6, 10, 16, 5), calendar: newYork)
        #expect(status.occurrence?.date == at(2026, 6, 10, 16))
    }

    @Test func aReminderMovedEarlierIsDueOnceThatTimeComes() throws {
        let spec = reminder(start: local(2026, 6, 10, 17))
        let moved = try #require(shifting(spec, .hourEarlier, now: at(2026, 6, 10, 14)))
        let status = ReminderTimeline.status(of: spec, states: moved.states, now: at(2026, 6, 10, 16, 30), calendar: newYork)
        #expect(status.section == .due)
        #expect(status.occurrence?.local == local(2026, 6, 10, 17))
    }

    @Test func aReminderMovedLaterIsntDueAtItsOldTime() throws {
        let spec = reminder(start: local(2026, 6, 10, 17))
        let moved = try #require(shifting(spec, .dayLater, now: at(2026, 6, 10, 14)))
        let status = ReminderTimeline.status(of: spec, states: moved.states, now: at(2026, 6, 10, 18), calendar: newYork)
        #expect(status.section == .upcoming)
        #expect(status.nextDate == at(2026, 6, 11, 17))
    }

    @Test func doneAfterAMoveFinishesTheMovedOccurrence() throws {
        let spec = reminder(start: local(2026, 6, 10, 17))
        let moved = try #require(shifting(spec, .hourEarlier, now: at(2026, 6, 10, 14)))
        let change = ReminderActions.markDone(spec, states: moved.states, now: at(2026, 6, 10, 16, 30), calendar: newYork)
        #expect(change.reminder.isCompleted)
    }

    @Test func doneCompletesAOneOff() {
        let now = at(2026, 6, 10, 12)
        let change = ReminderActions.markDone(reminder(start: local(2026, 6, 10)), states: [], now: now, calendar: newYork)
        #expect(change.reminder.isCompleted)
        #expect(change.reminder.completedAt == now)
        #expect(change.states.isEmpty)
    }

    @Test func doneCompletesAToDo() {
        let change = ReminderActions.markDone(ReminderSpec(title: "Tea"), states: [], now: at(2026, 6, 10), calendar: newYork)
        #expect(change.reminder.isCompleted)
    }

    @Test func doneOnTheLastOccurrenceCompletesTheReminder() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(2))
        let spec = reminder(start: local(2026, 6, 10), rule: rule)
        let change = ReminderActions.markDone(spec, states: [], now: at(2026, 6, 11, 12), calendar: newYork)
        #expect(change.reminder.isCompleted)
        #expect(change.states.count == 1)
    }

    @Test func doneActsOnTheOccurrenceItWasGiven() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let change = ReminderActions.markDone(
            spec, states: [], occurrence: local(2026, 6, 8), now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(change.states.map(\.occurrence) == [local(2026, 6, 8)])
    }

    @Test func doneClosesOlderSnoozesButNotNewerOnes() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let now = at(2026, 6, 10, 12)
        let older = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 9), snoozedUntil: at(2026, 6, 15))
        let newer = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 11), snoozedUntil: at(2026, 6, 15))
        let change = ReminderActions.markDone(
            spec, states: [older, newer], occurrence: local(2026, 6, 10), now: now, calendar: newYork)
        #expect(Set(change.states.map(\.occurrence)) == [local(2026, 6, 9), local(2026, 6, 10)])
        #expect(change.states.allSatisfy { $0.doneAt == now && $0.snoozedUntil == nil })
    }

    @Test func doneKeepsASnoozeCount() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let snoozed = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 10), snoozedUntil: at(2026, 6, 10, 13), snoozeCount: 2)
        let change = ReminderActions.markDone(
            spec, states: [snoozed], occurrence: local(2026, 6, 10), now: at(2026, 6, 10, 12), calendar: newYork)
        #expect(change.states.first?.snoozeCount == 2)
        #expect(change.states.first?.snoozedUntil == nil)
    }

    @Test func snoozingAgainCountsUp() {
        let spec = reminder(start: local(2026, 6, 10))
        let now = at(2026, 6, 10, 9, 5)
        let first = ReminderActions.snooze(spec, states: [], until: at(2026, 6, 10, 10), now: now, calendar: newYork)!
        let second = ReminderActions.snooze(spec, states: first.states, until: at(2026, 6, 10, 11), now: at(2026, 6, 10, 10), calendar: newYork)!
        #expect(second.states.first?.snoozeCount == 2)
        #expect(second.states.first?.snoozedUntil == at(2026, 6, 10, 11))
        #expect(second.states.first?.occurrence == local(2026, 6, 10))
    }

    @Test func doneOnOneHourlyOccurrenceLeavesTheRepeatedHoursOtherOneDue() throws {
        // Hourly from midnight on the day New York's clocks go back, so 1:00 comes round twice.
        let hourly = reminder(start: local(2026, 11, 1, 0, 0), rule: RecurrenceRule(.hours(interval: 1)))
        let firstOne = utc("2026-11-01T05:00:00Z")
        let secondOne = utc("2026-11-01T06:00:00Z")
        let done = ReminderActions.markDone(hourly, states: [], now: firstOne.addingTimeInterval(300), calendar: newYork)
        #expect(done.states.map(\.occurrence) == [local(2026, 11, 1, 1, 0)])
        let before = ReminderTimeline.status(of: hourly, states: done.states, now: firstOne.addingTimeInterval(600), calendar: newYork)
        #expect(before.nextDate == secondOne)
        let after = ReminderTimeline.status(of: hourly, states: done.states, now: secondOne.addingTimeInterval(300), calendar: newYork)
        #expect(after.section == .due)
        #expect(after.occurrence?.date == secondOne)
        // Snoozing and then finishing the second one leaves the first as it was.
        let snoozed = try #require(ReminderActions.snooze(
            hourly, states: done.states, until: secondOne.addingTimeInterval(900), now: secondOne.addingTimeInterval(300),
            calendar: newYork))
        #expect(snoozed.states.first?.occurrence.isSecondInstance == true)
        let states = done.states + snoozed.states
        let second = ReminderActions.markDone(hourly, states: states, now: secondOne.addingTimeInterval(1_200), calendar: newYork)
        #expect(second.states.map(\.occurrence.isSecondInstance) == [true])
    }

    @Test func snoozingAgainWhileTheNextOccurrenceIsShownActsOnTheSnoozedOne() throws {
        let hourly = reminder(start: local(2026, 6, 10, 9, 0), rule: RecurrenceRule(.hours(interval: 1)))
        let first = try #require(ReminderActions.snooze(
            hourly, states: [], until: at(2026, 6, 10, 10, 2), now: at(2026, 6, 10, 9, 2), calendar: newYork))
        #expect(first.states.first?.occurrence == local(2026, 6, 10, 9, 0))
        // 10:00 comes before the snooze ends, so it's what the list shows.
        let shown = ReminderTimeline.status(of: hourly, states: first.states, now: at(2026, 6, 10, 9, 3), calendar: newYork)
        #expect(shown.occurrence?.local == local(2026, 6, 10, 10, 0))
        let again = try #require(ReminderActions.snooze(
            hourly, states: first.states, until: at(2026, 6, 10, 9, 13), now: at(2026, 6, 10, 9, 3), calendar: newYork))
        #expect(again.states.first?.occurrence == local(2026, 6, 10, 9, 0))
        #expect(again.states.first?.snoozeCount == 2)
        let back = ReminderTimeline.status(of: hourly, states: again.states, now: at(2026, 6, 10, 9, 14), calendar: newYork)
        #expect(back.section == .due)
        #expect(back.occurrence?.local == local(2026, 6, 10, 9, 0))
    }

    @Test func doneLeavesOlderMissedSnoozesAndMovesOutOfDone() {
        let spec = reminder(start: local(2026, 6, 1), rule: .daily)
        let now = at(2026, 6, 10, 9, 5)
        let snoozed = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 8), snoozedUntil: at(2026, 6, 8, 9, 10), snoozeCount: 1)
        let moved = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 6, 9), movedTo: at(2026, 6, 9, 10))
        let change = ReminderActions.markDone(spec, states: [snoozed, moved], now: now, calendar: newYork)
        #expect(Set(change.states.map(\.occurrence)) == [local(2026, 6, 8), local(2026, 6, 9), local(2026, 6, 10)])
        #expect(change.states.filter { $0.doneAt != nil }.map(\.occurrence) == [local(2026, 6, 10)])
        #expect(change.states.allSatisfy { $0.snoozedUntil == nil && $0.movedTo == nil })
        // Only today is listed as done, and the missed ones don't come back as due.
        let done = ReminderList.groups(reminders: [spec], states: change.states, show: .done, now: now, calendar: newYork)
        #expect(done.flatMap(\.rows).map(\.doneOccurrence) == [local(2026, 6, 10)])
        let status = ReminderTimeline.status(of: spec, states: change.states, now: now, calendar: newYork)
        #expect(status.section == .upcoming)
    }

    @Test func aToDoCantBeSnoozed() {
        #expect(ReminderActions.snooze(ReminderSpec(title: "Tea"), states: [], until: at(2026, 6, 11), now: at(2026, 6, 10), calendar: newYork) == nil)
    }

    @Test func aCompletedReminderCantBeSnoozed() {
        var spec = reminder(start: local(2026, 6, 10))
        spec.isCompleted = true
        #expect(ReminderActions.snooze(spec, states: [], until: at(2026, 6, 11), now: at(2026, 6, 10), calendar: newYork) == nil)
    }
}

struct ReminderListTests {
    private func sections(_ groups: [ReminderList.Group]) -> [ReminderStatus.Section] { groups.map(\.section) }

    @Test func emptySectionsAreLeftOutAndTheRestKeepTheirOrder() {
        let now = at(2026, 6, 10, 12)
        let groups = ReminderList.groups(
            reminders: [reminder(start: local(2026, 6, 20)), reminder(start: local(2026, 6, 1)), ReminderSpec(title: "Later")],
            states: [], now: now, calendar: newYork)
        #expect(sections(groups) == [.due, .upcoming, .noDate])
    }

    @Test func dueIsOldestFirstAndUpcomingSoonestFirst() {
        let now = at(2026, 6, 10, 12)
        let groups = ReminderList.groups(
            reminders: [
                reminder("Recent", start: local(2026, 6, 9)), reminder("Old", start: local(2026, 6, 1)),
                reminder("Far", start: local(2026, 8, 1)), reminder("Near", start: local(2026, 7, 1)),
            ],
            states: [], now: now, calendar: newYork)
        #expect(groups[0].rows.map(\.reminder.title) == ["Old", "Recent"])
        #expect(groups[1].rows.map(\.reminder.title) == ["Near", "Far"])
    }

    @Test func eachFinishedOccurrenceOfARepeatingReminderIsInDone() {
        let daily = reminder("Pills", start: local(2026, 6, 1), rule: .daily)
        let states = [
            OccurrenceState(reminderID: daily.id, occurrence: local(2026, 6, 8), doneAt: at(2026, 6, 8, 10)),
            OccurrenceState(reminderID: daily.id, occurrence: local(2026, 6, 9), doneAt: at(2026, 6, 9, 10)),
        ]
        let now = at(2026, 6, 10, 12)
        let done = ReminderList.groups(reminders: [daily], states: states, show: .done, now: now, calendar: newYork)
        #expect(sections(done) == [.done])
        #expect(done[0].rows.map(\.doneOccurrence) == [local(2026, 6, 9), local(2026, 6, 8)])
        #expect(Set(done[0].rows.map(\.key)).count == 2)

        let upcoming = ReminderList.groups(reminders: [daily], states: states, show: .upcoming, now: now, calendar: newYork)
        #expect(sections(upcoming) == [.due])
        let both = ReminderList.groups(reminders: [daily], states: states, show: .all, now: now, calendar: newYork)
        #expect(sections(both) == [.due, .done])
    }

    @Test func aFinishedReminderIsOneRowInDone() {
        var once = reminder("Once", start: local(2026, 6, 1))
        once.isCompleted = true
        once.completedAt = at(2026, 6, 1, 10)
        let done = ReminderList.groups(reminders: [once], states: [], show: .done, now: at(2026, 6, 10), calendar: newYork)
        #expect(done.flatMap(\.rows).map(\.doneAt) == [at(2026, 6, 1, 10)])
        #expect(ReminderList.groups(reminders: [once], states: [], show: .upcoming, now: at(2026, 6, 10), calendar: newYork).isEmpty)
    }

    @Test func reopeningAnOccurrenceTakesItOutOfDone() throws {
        var daily = reminder("Pills", start: local(2026, 6, 1), rule: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(10)))
        daily.isCompleted = true
        daily.completedAt = at(2026, 6, 10, 10)
        let last = OccurrenceState(reminderID: daily.id, occurrence: local(2026, 6, 10), doneAt: at(2026, 6, 10, 10))
        let change = try #require(ReminderActions.reopen(daily, states: [last], occurrence: local(2026, 6, 10)))
        #expect(change.states.first?.doneAt == nil)
        #expect(!change.reminder.isCompleted)
        #expect(ReminderActions.reopen(daily, states: [], occurrence: local(2026, 6, 10)) == nil)
    }

    @Test func doneIsNewestFirst() {
        var early = reminder("Early", start: local(2026, 6, 1))
        early.isCompleted = true
        early.completedAt = at(2026, 6, 1)
        var late = reminder("Late", start: local(2026, 6, 2))
        late.isCompleted = true
        late.completedAt = at(2026, 6, 2)
        let groups = ReminderList.groups(reminders: [early, late], states: [], now: at(2026, 6, 10), calendar: newYork)
        #expect(groups[0].rows.map(\.reminder.title) == ["Late", "Early"])
    }

    @Test func aCategoryFilterKeepsOnlyThatCategory() {
        let work = UUID()
        let groups = ReminderList.groups(
            reminders: [reminder("Work", start: local(2026, 7, 1), category: work), reminder("Home", start: local(2026, 7, 2))],
            states: [], categoryID: work, now: at(2026, 6, 10), calendar: newYork)
        #expect(groups.flatMap(\.rows).map(\.reminder.title) == ["Work"])
    }

    @Test func searchLooksInTitlesAndNotesAndIgnoresCase() {
        let groups = ReminderList.groups(
            reminders: [
                reminder("Buy MILK", start: local(2026, 7, 1)), reminder("Shop", start: local(2026, 7, 2), notes: "- [ ] milk"),
                reminder("Call", start: local(2026, 7, 3)),
            ],
            states: [], search: " milk ", now: at(2026, 6, 10), calendar: newYork)
        #expect(groups.flatMap(\.rows).map(\.reminder.title) == ["Buy MILK", "Shop"])
    }
}

struct QuickTimesTests {
    private func labels(_ now: Date) -> [String] { QuickTimes.options(now: now, calendar: newYork).map(\.label) }

    @Test func theMorningOffersAllFour() {
        #expect(labels(at(2026, 6, 10, 9)) == ["10 min", "1 hour", "This evening", "Tomorrow 9:00"])
    }

    @Test func thisEveningDropsOutOnceItsTooClose() {
        #expect(labels(at(2026, 6, 10, 17, 30)) == ["10 min", "1 hour", "Tomorrow 9:00"])
    }

    @Test func timesRoundUpToAWholeMinute() {
        let now = newYork.date(byAdding: .second, value: 30, to: at(2026, 6, 10, 9, 0))!
        #expect(QuickTimes.options(now: now, calendar: newYork)[0].start == local(2026, 6, 10, 9, 11))
    }

    @Test func aWholeMinuteStaysPut() {
        #expect(QuickTimes.options(now: at(2026, 6, 10, 9, 0), calendar: newYork)[0].start == local(2026, 6, 10, 9, 10))
    }

    @Test func quickTimesAfterTheClocksGoBackAreStillAhead() {
        // 1:55 the first time round on the day New York's clocks go back.
        let now = utc("2026-11-01T05:55:00Z")
        let options = QuickTimes.options(now: now, calendar: newYork)
        #expect(options[0].start.date(in: newYork) == now.addingTimeInterval(600))
        #expect(options[1].start.date(in: newYork) == now.addingTimeInterval(3_600))
        let spec = reminder(start: options[0].start)
        #expect(ReminderTimeline.status(of: spec, states: [], now: now, calendar: newYork).section == .today)
    }

    @Test func tomorrowCrossesTheMonth() {
        let options = QuickTimes.options(now: at(2026, 6, 30, 22), calendar: newYork, morningHour: 7)
        #expect(options.last?.label == "Tomorrow 7:00")
        #expect(options.last?.start == local(2026, 7, 1, 7))
    }
}
