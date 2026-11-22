import Foundation
import Testing
@testable import ReminderCore

struct LocalTimeTests {
    @Test func dayNumbersRoundTrip() {
        for dayNumber in stride(from: -800_000, through: 800_000, by: 997) {
            #expect(LocalDate(dayNumber: dayNumber).dayNumber == dayNumber)
        }
        #expect(LocalDate(year: 1970, month: 1, day: 1).dayNumber == 0)
        #expect(LocalDate(year: 2026, month: 10, day: 27).weekday == .tuesday)
        #expect(LocalDate(year: 2028, month: 2, day: 29).adding(days: 1) == LocalDate(year: 2028, month: 3, day: 1))
    }

    @Test func dayArithmeticMatchesFoundation() {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "GMT")!
        var date = LocalDate(year: 1999, month: 12, day: 25)
        for _ in 0..<1_500 {
            let noon = gregorian.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: 12))!
            #expect(date.weekday.rawValue == gregorian.component(.weekday, from: noon))
            let length = gregorian.range(of: .day, in: .month, for: noon)!.count
            #expect(LocalDate.daysInMonth(year: date.year, month: date.month) == length)
            date = date.adding(days: 29)
        }
    }

    @Test func skippedTimeResolvesToTheEndOfTheGap() {
        #expect(local(2026, 3, 8, 2, 30).date(in: newYork) == utc("2026-03-08T07:00:00Z"))
    }

    @Test func repeatedTimeResolvesToItsFirstInstance() {
        #expect(local(2026, 11, 1, 1, 30).date(in: newYork) == utc("2026-11-01T05:30:00Z"))
    }

    @Test func theSecondInstanceOfARepeatedTimeResolvesAfterTheChange() {
        var second = local(2026, 11, 1, 1, 30)
        second.isSecondInstance = true
        #expect(second.date(in: newYork) == utc("2026-11-01T06:30:00Z"))
        #expect(LocalDateTime(utc("2026-11-01T06:30:00Z"), calendar: newYork) == second)
        #expect(LocalDateTime(utc("2026-11-01T05:30:00Z"), calendar: newYork) == local(2026, 11, 1, 1, 30))
        #expect(local(2026, 11, 1, 1, 59) < second && second < local(2026, 11, 1, 2, 0))
        #expect(second.description != local(2026, 11, 1, 1, 30).description)
        // Outside a repeated hour the mark changes nothing.
        var ordinary = local(2026, 10, 27, 1, 30)
        ordinary.isSecondInstance = true
        #expect(ordinary.date(in: newYork) == local(2026, 10, 27, 1, 30).date(in: newYork))
    }

    @Test func aHalfHourRepeatHasItsOwnSecondInstance() {
        // Lord Howe Island goes back from 2:00 to 1:30 on 2026-04-05.
        let lordHowe = Calendar.reminders(timeZone: TimeZone(identifier: "Australia/Lord_Howe")!, firstWeekday: 1)
        var second = LocalDateTime(year: 2026, month: 4, day: 5, hour: 1, minute: 45)
        #expect(second.date(in: lordHowe) == utc("2026-04-04T14:45:00Z"))
        second.isSecondInstance = true
        #expect(second.date(in: lordHowe) == utc("2026-04-04T15:15:00Z"))
        #expect(LocalDateTime(utc("2026-04-04T15:15:00Z"), calendar: lordHowe) == second)
    }

    @Test func aHalfHourGapResolvesToItsEndOnTheSameDay() {
        // Lord Howe Island goes forward from 2:00 to 2:30 on 2026-10-04.
        let lordHowe = Calendar.reminders(timeZone: TimeZone(identifier: "Australia/Lord_Howe")!, firstWeekday: 1)
        let endOfGap = utc("2026-10-03T15:30:00Z")
        #expect(LocalDateTime(year: 2026, month: 10, day: 4, hour: 2, minute: 0).date(in: lordHowe) == endOfGap)
        #expect(LocalDateTime(year: 2026, month: 10, day: 4, hour: 2, minute: 15).date(in: lordHowe) == endOfGap)
        #expect(LocalDateTime(year: 2026, month: 10, day: 4, hour: 2, minute: 45).date(in: lordHowe) == utc("2026-10-03T15:45:00Z"))
        let found = RecurrenceEngine.occurrences(
            start: LocalDateTime(year: 2026, month: 10, day: 3, hour: 2, minute: 0), rule: .daily, calendar: lordHowe,
            from: utc("2026-10-02T00:00:00Z"), through: .distantFuture, limit: 3)
        #expect(found.map(\.date) == [utc("2026-10-02T15:30:00Z"), endOfGap, utc("2026-10-04T15:00:00Z")])
    }

    @Test func theSecondInstanceSurvivesEncoding() throws {
        var second = local(2026, 11, 1, 1, 30)
        second.isSecondInstance = true
        let decoded = try JSONDecoder().decode(LocalDateTime.self, from: JSONEncoder().encode(second))
        #expect(decoded == second)
        // Ordinary times encode as they always have.
        let plain = try JSONEncoder().encode(local(2026, 11, 1, 1, 30))
        #expect(!String(decoding: plain, as: UTF8.self).contains("isSecondInstance"))
        let old = Data(#"{"year":2026,"month":11,"day":1,"hour":1,"minute":30}"#.utf8)
        #expect(try JSONDecoder().decode(LocalDateTime.self, from: old) == local(2026, 11, 1, 1, 30))
    }

    @Test func ordinaryTimesResolveExactly() {
        #expect(local(2026, 10, 27, 0, 0).date(in: newYork) == utc("2026-10-27T04:00:00Z"))
        #expect(local(2026, 10, 27, 23, 59).date(in: newYork) == utc("2026-10-28T03:59:00Z"))
    }

    @Test func wallClockAdditionCrossesMidnight() {
        #expect(local(2026, 12, 31, 23, 30).adding(minutes: 45) == local(2027, 1, 1, 0, 15))
        #expect(local(2026, 1, 1, 0, 10).adding(minutes: -20) == local(2025, 12, 31, 23, 50))
        #expect(local(2026, 1, 1, 0, 0).adding(minutes: -1_440) == local(2025, 12, 31, 0, 0))
    }

    @Test func weekdaySetShiftsAcrossTheWeekBoundary() {
        #expect(WeekdaySet([.saturday, .monday]).shifted(by: 1) == [.sunday, .tuesday])
        #expect(WeekdaySet.everyDay.count == 7)
    }
}

struct RecurrenceEngineTests {
    func series(_ rule: RecurrenceRule?, _ start: LocalDateTime, from: Date? = nil, count: Int = 5) -> [LocalDateTime] {
        RecurrenceEngine.occurrences(
            start: start, rule: rule, calendar: newYork, from: from ?? start.date(in: newYork),
            through: .distantFuture, limit: count
        ).map(\.local)
    }

    @Test func aOneOffHappensOnce() {
        #expect(series(nil, local(2026, 10, 27)) == [local(2026, 10, 27)])
        #expect(series(nil, local(2026, 10, 27), from: at(2026, 10, 28)).isEmpty)
    }

    @Test func everyOtherDay() {
        #expect(series(RecurrenceRule(.days(interval: 2)), local(2026, 10, 27), count: 4) == [
            local(2026, 10, 27), local(2026, 10, 29), local(2026, 10, 31), local(2026, 11, 2),
        ])
    }

    @Test func weeklyOnChosenDaysStartsAtTheFirstMatch() {
        let rule = RecurrenceRule(.weeks(interval: 1, on: [.monday, .wednesday, .friday]))
        #expect(series(rule, local(2026, 10, 27), count: 4) == [
            local(2026, 10, 28), local(2026, 10, 30), local(2026, 11, 2), local(2026, 11, 4),
        ])
    }

    @Test func weeklyWithNoDaysUsesTheStartDay() {
        #expect(series(.weekly, local(2026, 10, 27), count: 2) == [local(2026, 10, 27), local(2026, 11, 3)])
    }

    @Test func everyOtherWeekCountsFromTheStartWeek() {
        let rule = RecurrenceRule(.weeks(interval: 2, on: [.monday]))
        #expect(series(rule, local(2026, 10, 27), count: 3) == [
            local(2026, 11, 9), local(2026, 11, 23), local(2026, 12, 7),
        ])
    }

    @Test func firstWeekdayDecidesWhichWeeksCount() {
        // A week starting on Monday puts Sunday Nov 1 in the same week as the Tuesday start.
        let monday = Calendar.reminders(timeZone: newYork.timeZone, firstWeekday: 2)
        let rule = RecurrenceRule(.weeks(interval: 2, on: [.sunday]))
        let dates = RecurrenceEngine.occurrences(
            start: local(2026, 10, 27), rule: rule, calendar: monday, from: at(2026, 10, 27),
            through: .distantFuture, limit: 2)
        #expect(dates.map(\.local) == [local(2026, 11, 1), local(2026, 11, 15)])
    }

    @Test func aSavedWeekStartOutranksTheCalendars() {
        // Saved with Sunday as the first day, the rule stays on the same weeks after the phone switches to Monday.
        let monday = Calendar.reminders(timeZone: newYork.timeZone, firstWeekday: 2)
        let rule = RecurrenceRule(.weeks(interval: 2, on: [.sunday]), weekStart: .sunday)
        let dates = RecurrenceEngine.occurrences(
            start: local(2026, 10, 27), rule: rule, calendar: monday, from: at(2026, 10, 27),
            through: .distantFuture, limit: 2)
        #expect(dates.map(\.local) == [local(2026, 11, 8), local(2026, 11, 22)])
    }

    @Test func rulesSavedWithoutAWeekStartStillDecode() throws {
        let rule = RecurrenceRule(.weeks(interval: 2, on: [.sunday]))
        let data = try JSONEncoder().encode(rule)
        #expect(!String(decoding: data, as: UTF8.self).contains("weekStart"))
        #expect(try JSONDecoder().decode(RecurrenceRule.self, from: data) == rule)
        let saved = RecurrenceRule(.weeks(interval: 2, on: [.sunday]), weekStart: .monday)
        #expect(try JSONDecoder().decode(RecurrenceRule.self, from: JSONEncoder().encode(saved)) == saved)
    }

    @Test func monthlyOnThe31stFallsOnTheLastDay() {
        let rule = RecurrenceRule(.months(interval: 1, on: .day(31)))
        #expect(series(rule, local(2027, 1, 31)) == [
            local(2027, 1, 31), local(2027, 2, 28), local(2027, 3, 31), local(2027, 4, 30), local(2027, 5, 31),
        ])
        #expect(series(rule, local(2028, 1, 31), count: 2) == [local(2028, 1, 31), local(2028, 2, 29)])
    }

    @Test func monthlyOnTheLastDay() {
        let rule = RecurrenceRule(.months(interval: 1, on: .lastDay))
        #expect(series(rule, local(2026, 10, 27), count: 5) == [
            local(2026, 10, 31), local(2026, 11, 30), local(2026, 12, 31), local(2027, 1, 31), local(2027, 2, 28),
        ])
    }

    @Test func monthlyOnTheNthWeekday() {
        let rule = RecurrenceRule(.months(interval: 1, on: .weekday(.tuesday, ordinal: 2)))
        #expect(series(rule, local(2026, 10, 27), count: 3) == [
            local(2026, 11, 10), local(2026, 12, 8), local(2027, 1, 12),
        ])
    }

    @Test func monthlyOnTheLastWeekday() {
        let rule = RecurrenceRule(.months(interval: 1, on: .weekday(.friday, ordinal: -1)))
        #expect(series(rule, local(2026, 10, 27), count: 3) == [
            local(2026, 10, 30), local(2026, 11, 27), local(2026, 12, 25),
        ])
    }

    @Test func negativeOrdinalsCountBackFromTheLast() {
        // June 2026 has Mondays on the 1st, 8th, 15th, 22nd and 29th.
        #expect(RecurrenceEngine.day(of: .weekday(.monday, ordinal: -1), year: 2026, month: 6) == 29)
        #expect(RecurrenceEngine.day(of: .weekday(.monday, ordinal: -2), year: 2026, month: 6) == 22)
        #expect(RecurrenceEngine.day(of: .weekday(.monday, ordinal: -5), year: 2026, month: 6) == 1)
        // July 2026 has only four Mondays, so it has no fifth to last.
        #expect(RecurrenceEngine.day(of: .weekday(.monday, ordinal: -5), year: 2026, month: 7) == nil)
        #expect(RecurrenceEngine.day(of: .weekday(.monday, ordinal: -6), year: 2026, month: 6) == nil)
    }

    @Test func aFifthWeekdaySkipsMonthsWithoutOne() {
        let rule = RecurrenceRule(.months(interval: 1, on: .weekday(.monday, ordinal: 5)))
        #expect(series(rule, local(2026, 11, 1), count: 2) == [local(2026, 11, 30), local(2027, 3, 29)])
    }

    @Test func everyThreeMonths() {
        let rule = RecurrenceRule(.months(interval: 3, on: .day(15)))
        #expect(series(rule, local(2026, 11, 15), count: 3) == [
            local(2026, 11, 15), local(2027, 2, 15), local(2027, 5, 15),
        ])
    }

    @Test func yearlyFromALeapDay() {
        #expect(series(.yearly, local(2028, 2, 29)) == [
            local(2028, 2, 29), local(2029, 2, 28), local(2030, 2, 28), local(2031, 2, 28), local(2032, 2, 29),
        ])
    }

    @Test func endsAfterACount() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(3))
        #expect(series(rule, local(2026, 10, 27), count: 10) == [
            local(2026, 10, 27), local(2026, 10, 28), local(2026, 10, 29),
        ])
    }

    @Test func aCountIncludesOccurrencesBeforeTheWindow() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(3))
        let later = RecurrenceEngine.occurrences(
            start: local(2026, 10, 27), rule: rule, calendar: newYork, from: at(2026, 10, 28),
            through: .distantFuture, limit: 10)
        #expect(later.map(\.index) == [1, 2])
    }

    @Test func endsOnADateInclusive() {
        let rule = RecurrenceRule(.days(interval: 1), end: .onDate(LocalDate(year: 2026, month: 10, day: 29)))
        #expect(series(rule, local(2026, 10, 27), count: 10) == [
            local(2026, 10, 27), local(2026, 10, 28), local(2026, 10, 29),
        ])
    }

    @Test func anEndDateAppliesToWeeklyAndMinuteRules() {
        let lastDay = LocalDate(year: 2026, month: 10, day: 30)
        let weekly = RecurrenceRule(.weeks(interval: 1, on: [.friday]), end: .onDate(lastDay))
        #expect(series(weekly, local(2026, 10, 27), count: 10) == [local(2026, 10, 30)])
        let minutes = RecurrenceRule(.minutes(interval: 720), end: .onDate(lastDay))
        #expect(series(minutes, local(2026, 10, 30), count: 10) == [local(2026, 10, 30), local(2026, 10, 30, 21, 0)])
    }

    @Test func everyNinetyMinutes() {
        #expect(series(RecurrenceRule(.minutes(interval: 90)), local(2026, 10, 27), count: 3) == [
            local(2026, 10, 27, 9, 0), local(2026, 10, 27, 10, 30), local(2026, 10, 27, 12, 0),
        ])
    }

    @Test func minuteRulesJumpToTheWindowWithExactIndexes() {
        let rule = RecurrenceRule(.minutes(interval: 5))
        let found = RecurrenceEngine.occurrences(
            start: local(2026, 10, 27, 9, 0), rule: rule, calendar: newYork, from: at(2026, 10, 27, 10, 2),
            through: .distantFuture, limit: 2)
        #expect(found.map(\.index) == [13, 14])
        #expect(found.map(\.local) == [local(2026, 10, 27, 10, 5), local(2026, 10, 27, 10, 10)])
    }

    @Test func hourlyRulesCountElapsedTimeThroughFallBack() {
        let found = RecurrenceEngine.occurrences(
            start: local(2026, 11, 1, 0, 0), rule: RecurrenceRule(.hours(interval: 1)), calendar: newYork,
            from: at(2026, 11, 1, 0, 0), through: .distantFuture, limit: 4)
        #expect(found.map(\.date) == [
            utc("2026-11-01T04:00:00Z"), utc("2026-11-01T05:00:00Z"),
            utc("2026-11-01T06:00:00Z"), utc("2026-11-01T07:00:00Z"),
        ])
        #expect(found.map(\.local.hour) == [0, 1, 1, 2])
        // The two 1:00s are different occurrences, so they need different identities.
        #expect(found.map(\.local.isSecondInstance) == [false, false, true, false])
        #expect(Set(found.map(\.local)).count == 4)
        #expect(found.map { $0.local.date(in: newYork) } == found.map(\.date))
    }

    @Test func dailyRulesKeepTheWallClockThroughFallBack() {
        let found = RecurrenceEngine.occurrences(
            start: local(2026, 10, 31), rule: .daily, calendar: newYork, from: at(2026, 10, 31),
            through: .distantFuture, limit: 2)
        #expect(found.map(\.date) == [utc("2026-10-31T13:00:00Z"), utc("2026-11-01T14:00:00Z")])
    }

    @Test func aSkippedTimeKeepsItsIdentityInASeries() {
        let found = RecurrenceEngine.occurrences(
            start: local(2026, 3, 7, 2, 30), rule: .daily, calendar: newYork, from: at(2026, 3, 7, 2, 30),
            through: .distantFuture, limit: 3)
        #expect(found.map(\.date) == [
            utc("2026-03-07T07:30:00Z"), utc("2026-03-08T07:00:00Z"), utc("2026-03-09T06:30:00Z"),
        ])
        #expect(found.map(\.local.hour) == [2, 2, 2])
    }

    @Test func dailyFastForwardKeepsExactIndexes() {
        let start = local(2020, 1, 1)
        let from = at(2026, 10, 27, 0, 0)
        let fast = RecurrenceEngine.occurrences(
            start: start, rule: RecurrenceRule(.days(interval: 3)), calendar: newYork, from: from,
            through: .distantFuture, limit: 5)
        let slow = Array(
            (0..<2_000).lazy
                .map { k in (k, LocalDateTime(start.localDate.adding(days: 3 * k), hour: 9, minute: 0)) }
                .filter { $0.1.date(in: newYork) >= from }
                .prefix(5))
        #expect(fast.map(\.index) == slow.map(\.0))
        #expect(fast.map(\.local) == slow.map(\.1))
    }

    @Test func throughBoundsTheSeries() {
        let found = RecurrenceEngine.occurrences(
            start: local(2026, 10, 27), rule: .daily, calendar: newYork, from: at(2026, 10, 27),
            through: at(2026, 10, 29), limit: 100)
        #expect(found.count == 3)
    }

    @Test func aFloatingTimeFollowsTheCalendarsZone() {
        let london = Calendar.reminders(timeZone: TimeZone(identifier: "Europe/London")!, firstWeekday: 1)
        #expect(local(2026, 10, 27).date(in: london) == utc("2026-10-27T09:00:00Z"))
        #expect(local(2026, 10, 27).date(in: newYork) == utc("2026-10-27T13:00:00Z"))
    }

    @Test func nextFindsTheFirstOccurrenceOnOrAfterADate() {
        let next = RecurrenceEngine.next(
            start: local(2026, 10, 1), rule: .daily, calendar: newYork, onOrAfter: at(2026, 10, 27, 9, 1))
        #expect(next?.local == local(2026, 10, 28))
    }
}
