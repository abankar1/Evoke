import EventKit
import Foundation
import ReminderCore
import Testing
@testable import Evoke

/// Repeats this app can't say exactly come in as non-repeating, not as a different schedule.
struct ReminderImportRepeatTests {
    let start = LocalDateTime(year: 2030, month: 6, day: 12, hour: 9)

    private func rule(
        _ frequency: EKRecurrenceFrequency, weekdays: [EKRecurrenceDayOfWeek]? = nil, monthDays: [NSNumber]? = nil,
        months: [NSNumber]? = nil, positions: [NSNumber]? = nil
    ) -> RecurrenceRule? {
        ReminderImportMapper.rule(from: EKRecurrenceRule(
            recurrenceWith: frequency, interval: 1, daysOfTheWeek: weekdays, daysOfTheMonth: monthDays,
            monthsOfTheYear: months, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: positions, end: nil), start: start)
    }

    @Test func severalDaysOfTheMonthDontRepeat() {
        #expect(rule(.monthly, monthDays: [1, 15]) == nil)
    }

    @Test func theFirstWeekdayOfTheMonthDoesntRepeat() {
        let weekdays: [EKWeekday] = [.monday, .tuesday, .wednesday, .thursday, .friday]
        #expect(rule(.monthly, weekdays: weekdays.map { EKRecurrenceDayOfWeek($0) }, positions: [1]) == nil)
    }

    @Test func oneWeekdayWithAPositionStillCarriesOver() {
        #expect(rule(.monthly, weekdays: [EKRecurrenceDayOfWeek(.friday)], positions: [-1])
            == RecurrenceRule(.months(interval: 1, on: .weekday(.friday, ordinal: -1))))
    }

    @Test func severalMonthsOfTheYearDontRepeat() {
        #expect(rule(.yearly, months: [1, 7]) == nil)
    }

    @Test func aYearlyRepeatInAnotherMonthDoesntRepeat() {
        #expect(rule(.yearly, months: [9]) == nil)
    }

    @Test func aYearlyRepeatInTheStartMonthCarriesOver() {
        #expect(rule(.yearly, months: [6]) == RecurrenceRule(.years(interval: 1)))
    }
}
