import CoreLocation
import EventKit
import Foundation
import ReminderCore
import Testing
@testable import Nudge

/// Real EventKit objects, which can be built without access to anyone's reminders.
struct ReminderImportTests {
    let store = EKEventStore()
    let calendar = Calendar.reminders()
    let start = LocalDateTime(year: 2030, month: 6, day: 12, hour: 9) // A Wednesday.

    private func reminder(_ title: String = "Bins") -> EKReminder {
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        return reminder
    }

    private func spec(_ reminder: EKReminder) -> ReminderSpec {
        ReminderImportMapper.spec(from: reminder, calendar: calendar, morningHour: 8)
    }

    @Test func aReminderWithNoDateHasNoAlert() {
        let source = reminder()
        source.notes = "Black one"
        let result = spec(source)
        #expect(result.title == "Bins")
        #expect(result.notes == "Black one")
        #expect(result.trigger == .none)
    }

    @Test func aDueDateAndTimeCarryOver() {
        let source = reminder()
        source.dueDateComponents = DateComponents(year: 2030, month: 6, day: 12, hour: 14, minute: 30)
        #expect(spec(source).trigger == .time(TimeTrigger(start: LocalDateTime(year: 2030, month: 6, day: 12, hour: 14, minute: 30))))
    }

    @Test func aDateWithNoTimeMeansThatMorning() {
        let source = reminder()
        source.dueDateComponents = DateComponents(year: 2030, month: 6, day: 12)
        #expect(spec(source).trigger == .time(TimeTrigger(start: LocalDateTime(year: 2030, month: 6, day: 12, hour: 8))))
    }

    @Test func alarmsBeforeTheDueDateBecomePreAlarms() {
        let source = reminder()
        source.dueDateComponents = DateComponents(year: 2030, month: 6, day: 12, hour: 9, minute: 0)
        source.addAlarm(EKAlarm(relativeOffset: -900))
        source.addAlarm(EKAlarm(relativeOffset: -3_600))
        guard case .time(let trigger) = spec(source).trigger else {
            Issue.record("Expected a time")
            return
        }
        #expect(Set(trigger.preAlarmMinutes) == [15, 60])
    }

    @Test func aFixedAlarmStandsInForADueDate() {
        let date = LocalDateTime(year: 2030, month: 6, day: 12, hour: 7, minute: 15)
        let source = reminder()
        source.addAlarm(EKAlarm(absoluteDate: date.date(in: calendar)))
        #expect(spec(source).trigger == .time(TimeTrigger(start: date)))
    }

    @Test func aPlaceBecomesALocationReminder() {
        let place = EKStructuredLocation(title: "Home")
        place.geoLocation = CLLocation(latitude: 51.5, longitude: -0.12)
        place.radius = 150
        let alarm = EKAlarm()
        alarm.structuredLocation = place
        alarm.proximity = .leave
        let source = reminder()
        source.addAlarm(alarm)
        #expect(spec(source).trigger == .location(LocationTrigger(
            latitude: 51.5, longitude: -0.12, radius: 150, placeName: "Home", onArrive: false, onLeave: true)))
    }

    @Test func dailyAndYearlyRepeatsCarryOver() {
        #expect(ReminderImportMapper.rule(from: EKRecurrenceRule(recurrenceWith: .daily, interval: 2, end: nil), start: start)
            == RecurrenceRule(.days(interval: 2)))
        #expect(ReminderImportMapper.rule(from: EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil), start: start)
            == RecurrenceRule(.years(interval: 1)))
    }

    @Test func weeklyDaysCarryOver() {
        let rule = EKRecurrenceRule(
            recurrenceWith: .weekly, interval: 1,
            daysOfTheWeek: [EKRecurrenceDayOfWeek(.monday), EKRecurrenceDayOfWeek(.friday)],
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)
        #expect(ReminderImportMapper.rule(from: rule, start: start) == RecurrenceRule(.weeks(interval: 1, on: [.monday, .friday])))
    }

    @Test func aDayOfTheMonthCarriesOver() {
        let rule = EKRecurrenceRule(
            recurrenceWith: .monthly, interval: 1, daysOfTheWeek: nil, daysOfTheMonth: [15], monthsOfTheYear: nil,
            weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)
        #expect(ReminderImportMapper.rule(from: rule, start: start) == RecurrenceRule(.months(interval: 1, on: .day(15))))
    }

    @Test func theLastDayOfTheMonthCarriesOver() {
        let rule = EKRecurrenceRule(
            recurrenceWith: .monthly, interval: 1, daysOfTheWeek: nil, daysOfTheMonth: [-1], monthsOfTheYear: nil,
            weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)
        #expect(ReminderImportMapper.rule(from: rule, start: start) == RecurrenceRule(.months(interval: 1, on: .lastDay)))
    }

    @Test func aNumberedWeekdayCarriesOver() {
        let rule = EKRecurrenceRule(
            recurrenceWith: .monthly, interval: 1, daysOfTheWeek: [EKRecurrenceDayOfWeek(.tuesday, weekNumber: 2)],
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)
        #expect(ReminderImportMapper.rule(from: rule, start: start) == RecurrenceRule(.months(interval: 1, on: .weekday(.tuesday, ordinal: 2))))
    }

    @Test func aPlainMonthlyRepeatUsesTheDueDate() {
        #expect(ReminderImportMapper.rule(from: EKRecurrenceRule(recurrenceWith: .monthly, interval: 3, end: nil), start: start)
            == RecurrenceRule(.months(interval: 3, on: .day(12))))
    }

    @Test func aCountedEndCarriesOver() {
        let rule = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 5))
        #expect(ReminderImportMapper.rule(from: rule, start: start)?.end == .afterOccurrences(5))
    }

    @Test func anEndDateCarriesOver() {
        let last = LocalDateTime(year: 2030, month: 7, day: 1, hour: 12).date(in: calendar)
        let rule = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(end: last))
        #expect(ReminderImportMapper.rule(from: rule, start: start)?.end == .onDate(LocalDate(year: 2030, month: 7, day: 1)))
    }
}
