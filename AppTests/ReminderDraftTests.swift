import Foundation
import ReminderCore
import Testing
@testable import Evoke

struct ReminderDraftTests {
    let calendar = Calendar.reminders(timeZone: TimeZone(identifier: "America/New_York")!)
    let start = LocalDateTime(year: 2026, month: 6, day: 10, hour: 9, minute: 30)

    @Test func anUntouchedReminderComesBackIdentical() {
        let trigger = TimeTrigger(
            start: start, recurrence: .weekdays, preAlarmMinutes: [30, 5], nag: Nag(intervalMinutes: 5, maxDurationMinutes: 60))
        let spec = ReminderSpec(title: "Pills", notes: "Twice", trigger: .time(trigger), alertStyle: .alarm, soundID: "bell-classic", snoozeMinutes: 25)
        #expect(ReminderDraft(spec: spec, calendar: calendar).applied(to: spec, calendar: calendar) == spec)
    }

    // A repeating reminder that started on the 10th, opened on the 14th: the editor shows it from there.
    private var tenTimes: ReminderSpec {
        ReminderSpec(title: "Pills", trigger: .time(TimeTrigger(
            start: start, recurrence: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(10)))))
    }
    private var fromTheFourteenth: TimeTrigger {
        TimeTrigger(
            start: LocalDateTime(year: 2026, month: 6, day: 14, hour: 9, minute: 30),
            recurrence: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(6)))
    }

    @Test func aRepeatingReminderShownFromALaterRepeatComesBackIdenticalWhenLeftAlone() {
        // One reminder throughout: each new one gets its own id.
        let spec = tenTimes
        let draft = ReminderDraft(spec: spec, calendar: calendar, shownFrom: fromTheFourteenth)
        #expect(draft.when == fromTheFourteenth.start.date(in: calendar))
        #expect(draft.applied(to: spec, openedAs: spec, calendar: calendar) == spec)
    }

    @Test func aNewTimeStartsFromTheRepeatShown() {
        var draft = ReminderDraft(spec: tenTimes, calendar: calendar, shownFrom: fromTheFourteenth)
        draft.when = LocalDateTime(year: 2026, month: 6, day: 14, hour: 10, minute: 0).date(in: calendar)
        let saved = draft.applied(to: tenTimes, openedAs: tenTimes, calendar: calendar)
        #expect(saved.trigger == .time(TimeTrigger(
            start: LocalDateTime(year: 2026, month: 6, day: 14, hour: 10, minute: 0),
            recurrence: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(6)))))
    }

    @Test func newExtraAlertsAloneKeepTheStoredStart() {
        var draft = ReminderDraft(spec: tenTimes, calendar: calendar, shownFrom: fromTheFourteenth)
        draft.preAlarmMinutes = [10]
        let saved = draft.applied(to: tenTimes, openedAs: tenTimes, calendar: calendar)
        #expect(saved.trigger == .time(TimeTrigger(
            start: start, recurrence: RecurrenceRule(.days(interval: 1), end: .afterOccurrences(10)), preAlarmMinutes: [10])))
    }

    @Test func aMovedOneOffIsShownWhereItWentAndKeepsItsOwnTimeWhenLeftAlone() {
        let stored = ReminderSpec(title: "Call", trigger: .time(TimeTrigger(start: start)))
        let moved = TimeTrigger(start: LocalDateTime(year: 2026, month: 6, day: 10, hour: 11, minute: 0))
        var draft = ReminderDraft(spec: stored, calendar: calendar, shownFrom: moved)
        #expect(draft.when == moved.start.date(in: calendar))
        draft.title = "Call Mum"
        let saved = draft.applied(to: stored, openedAs: stored, calendar: calendar)
        #expect(saved.trigger == stored.trigger)
        #expect(saved.title == "Call Mum")
    }

    @Test func aPinnedTimeZoneSurvivesEditing() {
        let trigger = TimeTrigger(start: start, timeZoneID: "Asia/Tokyo")
        let spec = ReminderSpec(title: "Call", trigger: .time(trigger))
        #expect(ReminderDraft(spec: spec, calendar: calendar).applied(to: spec, calendar: calendar) == spec)
    }

    @Test func aLocationTriggerSurvivesEditing() {
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let spec = ReminderSpec(title: "Bins", trigger: .location(place))
        var draft = ReminderDraft(spec: spec, calendar: calendar)
        draft.title = "Bins out"
        #expect(draft.applied(to: spec, calendar: calendar).trigger == .location(place))
    }

    @Test func choosingAPlaceMakesItALocationReminder() {
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let spec = ReminderSpec(title: "Bins")
        var draft = ReminderDraft(spec: spec, calendar: calendar)
        draft.timing = .place
        draft.place = place
        #expect(draft.applied(to: spec, calendar: calendar).trigger == .location(place))
    }

    @Test func switchingFromAPlaceToNoAlertDropsThePlace() {
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let spec = ReminderSpec(title: "Bins", trigger: .location(place))
        var draft = ReminderDraft(spec: spec, calendar: calendar)
        draft.timing = .none
        #expect(draft.applied(to: spec, calendar: calendar).trigger == .none)
    }

    @Test func turningOffTheTimeMakesItAToDo() {
        let spec = ReminderSpec(title: "Tea", trigger: .time(TimeTrigger(start: start)))
        var draft = ReminderDraft(spec: spec, calendar: calendar)
        draft.hasTime = false
        #expect(draft.applied(to: spec, calendar: calendar).trigger == .none)
    }

    @Test func turningOnTheTimeUsesTheChosenMoment() {
        let spec = ReminderSpec(title: "Tea")
        var draft = ReminderDraft(spec: spec, calendar: calendar)
        draft.hasTime = true
        draft.when = start.date(in: calendar)
        #expect(draft.applied(to: spec, calendar: calendar).trigger == .time(TimeTrigger(start: start)))
    }

    @Test func aTitleIsTrimmed() {
        var draft = ReminderDraft(spec: ReminderSpec(title: ""), calendar: calendar)
        draft.title = "  Tea\n"
        #expect(draft.applied(to: ReminderSpec(title: ""), calendar: calendar).title == "Tea")
    }

    @Test func theSuggestedTimeIsAnHourOutOnFiveMinutes() {
        let now = start.date(in: calendar).addingTimeInterval(7 * 60 + 20)
        let suggested = ReminderDraft.suggestedTime(after: now)
        #expect(LocalDateTime(suggested, calendar: calendar) == LocalDateTime(year: 2026, month: 6, day: 10, hour: 10, minute: 40))
    }
}

struct RepeatEditorModelTests {
    /// A Tuesday, the 2nd of its month, and not near the end.
    let tuesday = LocalDateTime(year: 2026, month: 6, day: 9, hour: 9)

    @Test func changingUnitKeepsTheInterval() {
        let frequency = RecurrenceRule.Frequency.make(unit: .weeks, interval: 3, start: tuesday)
        #expect(frequency == .weeks(interval: 3, on: [.tuesday]))
        #expect(frequency.unit == .weeks)
        #expect(frequency.interval == 3)
    }

    @Test func changingIntervalKeepsTheDays() {
        let frequency = RecurrenceRule.Frequency.weeks(interval: 1, on: [.monday, .friday]).with(interval: 2)
        #expect(frequency == .weeks(interval: 2, on: [.monday, .friday]))
    }

    @Test func midMonthOffersTheDayAndItsWeekday() {
        #expect(RecurrenceRule.MonthlyPattern.choices(for: tuesday) == [.day(9), .weekday(.tuesday, ordinal: 2)])
    }

    @Test func theLastWeekOffersLast() {
        // 2026-06-30, a Tuesday and the last day of the month.
        let end = LocalDateTime(year: 2026, month: 6, day: 30, hour: 9)
        #expect(RecurrenceRule.MonthlyPattern.choices(for: end) == [.day(30), .weekday(.tuesday, ordinal: -1), .lastDay])
    }

    @Test func aFourthWeekdayNearTheEndOffersBoth() {
        // 2026-06-24: the 4th Wednesday, and also the last.
        let date = LocalDateTime(year: 2026, month: 6, day: 24, hour: 9)
        #expect(RecurrenceRule.MonthlyPattern.choices(for: date) == [.day(24), .weekday(.wednesday, ordinal: 4), .weekday(.wednesday, ordinal: -1)])
    }

    @Test func aSavedEndBeforeTheStartMovesToTheStart() {
        let early = RecurrenceRule(.days(interval: 1), end: .onDate(LocalDate(year: 2026, month: 6, day: 1)))
        let repaired = RepeatEditorView.endingNoEarlier(than: tuesday, early)
        #expect(repaired == RecurrenceRule(.days(interval: 1), end: .onDate(tuesday.localDate)))
    }

    @Test func anEndOnOrAfterTheStartIsLeftAlone() {
        let sameDay = RecurrenceRule(.days(interval: 1), end: .onDate(tuesday.localDate))
        let later = RecurrenceRule(.weeks(interval: 1, on: [.tuesday]), end: .onDate(tuesday.localDate.adding(days: 30)))
        let counted = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(5))
        for rule in [sameDay, later, counted] {
            #expect(RepeatEditorView.endingNoEarlier(than: tuesday, rule) == rule)
        }
        #expect(RepeatEditorView.endingNoEarlier(than: tuesday, nil) == nil)
    }
}

struct PreAlarmsTests {
    /// Turning off an imported 20 minutes takes it out of the reminder, but it has to stay listed to be turned back on.
    @Test func anOffsetItOpenedWithStaysListedOnceOff() {
        let choices = PreAlarmsView.choices(minutes: [], kept: [20])
        #expect(choices.contains(20))
        #expect(choices == choices.sorted())
    }

    @Test func theUsualLengthsAreListedOnce() {
        let choices = PreAlarmsView.choices(minutes: [10, 45], kept: [10])
        #expect(choices == [5, 10, 15, 30, 45, 60, 120, 360, 1_440, 2_880, 10_080])
    }
}

struct ChipFlowTests {
    private let chip = CGSize(width: 80, height: 30)

    @Test func chipsThatFitShareARow() {
        let frames = ChipFlow.frames(for: [chip, chip, chip], width: 300, spacing: 10)
        #expect(frames.map(\.minX) == [0, 90, 180])
        #expect(frames.allSatisfy { $0.minY == 0 })
    }

    @Test func aChipThatDoesntFitStartsANewRow() {
        let frames = ChipFlow.frames(for: [chip, chip, chip], width: 200, spacing: 10)
        #expect(frames.map(\.minX) == [0, 90, 0])
        #expect(frames.map(\.minY) == [0, 0, 40])
    }

    @Test func aRowIsAsTallAsItsTallestChip() {
        let tall = CGSize(width: 80, height: 50)
        let frames = ChipFlow.frames(for: [chip, tall, chip], width: 200, spacing: 10)
        #expect(frames[2].minY == 60)
    }

    @Test func aChipWiderThanTheRowIsCappedAndDoesntLeaveAnEmptyRow() {
        let frames = ChipFlow.frames(for: [CGSize(width: 500, height: 30), chip], width: 200, spacing: 10)
        #expect(frames[0].origin == .zero)
        #expect(frames[0].width == 200)
        #expect(frames[1].origin == CGPoint(x: 0, y: 40))
    }

    @Test func noChipsTakeNoRoom() {
        #expect(ChipFlow.frames(for: [], width: 200, spacing: 10).isEmpty)
    }
}
