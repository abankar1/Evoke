import Foundation
import ReminderCore
import Testing
@testable import Nudge

struct ReminderDraftTests {
    let calendar = Calendar.reminders(timeZone: TimeZone(identifier: "America/New_York")!)
    let start = LocalDateTime(year: 2026, month: 6, day: 10, hour: 9, minute: 30)

    @Test func anUntouchedReminderComesBackIdentical() {
        let trigger = TimeTrigger(
            start: start, recurrence: .weekdays, preAlarmMinutes: [30, 5], nag: Nag(intervalMinutes: 5, maxDurationMinutes: 60))
        let spec = ReminderSpec(title: "Pills", notes: "Twice", trigger: .time(trigger), alertStyle: .alarm, soundID: "bell-classic", snoozeMinutes: 25)
        #expect(ReminderDraft(spec: spec, calendar: calendar).applied(to: spec, calendar: calendar) == spec)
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
