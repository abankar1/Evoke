import Foundation

/// How a reminder repeats.
public struct RecurrenceRule: Hashable, Codable, Sendable {
    public enum Frequency: Hashable, Codable, Sendable {
        case minutes(interval: Int)
        case hours(interval: Int)
        case days(interval: Int)
        /// An empty `on` means the weekday of the first occurrence.
        case weeks(interval: Int, on: WeekdaySet)
        case months(interval: Int, on: MonthlyPattern)
        case years(interval: Int)
    }

    public enum MonthlyPattern: Hashable, Codable, Sendable {
        /// A day of the month; days past the month's end (29–31) fall on its last day.
        case day(Int)
        /// The `ordinal`-th such weekday (1…5), or counting back from the last one (-1 is the last, -2 the one
        /// before, down to -5). Months without it are skipped.
        case weekday(Weekday, ordinal: Int)
        case lastDay
    }

    public enum End: Hashable, Codable, Sendable {
        case never
        case afterOccurrences(Int)
        /// Inclusive.
        case onDate(LocalDate)
    }

    public var frequency: Frequency
    public var end: End
    /// The day an every-N-weeks rule counts its weeks from. Saving it with the rule keeps the reminder on the same
    /// weeks if the phone's First Day of Week setting later changes; when it's missing, the calendar's is used.
    public var weekStart: Weekday?

    public init(_ frequency: Frequency, end: End = .never, weekStart: Weekday? = nil) {
        self.frequency = frequency
        self.end = end
        self.weekStart = weekStart
    }

    public static let daily = RecurrenceRule(.days(interval: 1))
    public static let weekdays = RecurrenceRule(.weeks(interval: 1, on: .weekdays))
    public static let weekends = RecurrenceRule(.weeks(interval: 1, on: .weekend))
    public static let weekly = RecurrenceRule(.weeks(interval: 1, on: []))
    public static let yearly = RecurrenceRule(.years(interval: 1))
}

/// One instance of a reminder's schedule.
public struct Occurrence: Hashable, Sendable {
    /// Position in the series, counting from 0 at the first occurrence.
    public var index: Int
    /// The scheduled wall-clock time; this identifies the occurrence.
    public var local: LocalDateTime
    public var date: Date
}

public enum RecurrenceEngine {
    /// Guards against runaway loops on pathological rules.
    static let maxPeriods = 100_000

    /// Occurrences of the series starting at `start`, in order, with `from <= date <= through`, at most `limit`.
    /// `minutes`/`hours` rules step in elapsed time; the others keep the wall-clock time of `start`.
    public static func occurrences(
        start: LocalDateTime,
        rule: RecurrenceRule?,
        calendar: Calendar,
        from: Date,
        through: Date,
        limit: Int
    ) -> [Occurrence] {
        guard limit > 0, from <= through else { return [] }
        guard let rule else {
            let date = start.date(in: calendar)
            return from <= date && date <= through ? [Occurrence(index: 0, local: start, date: date)] : []
        }
        switch rule.frequency {
        case .minutes(let interval):
            return elapsedSeries(
                step: TimeInterval(max(1, interval) * 60), start: start, end: rule.end,
                calendar: calendar, from: from, through: through, limit: limit)
        case .hours(let interval):
            return elapsedSeries(
                step: TimeInterval(max(1, interval) * 3_600), start: start, end: rule.end,
                calendar: calendar, from: from, through: through, limit: limit)
        case .days, .weeks, .months, .years:
            return daySeries(start: start, rule: rule, calendar: calendar, from: from, through: through, limit: limit)
        }
    }

    /// The first occurrence at or after `date`.
    public static func next(
        start: LocalDateTime, rule: RecurrenceRule?, calendar: Calendar, onOrAfter date: Date
    ) -> Occurrence? {
        occurrences(start: start, rule: rule, calendar: calendar, from: date, through: .distantFuture, limit: 1).first
    }

    /// The last occurrence at or before `date`.
    public static func latest(
        start: LocalDateTime, rule: RecurrenceRule?, calendar: Calendar, onOrBefore date: Date
    ) -> Occurrence? {
        let first = start.date(in: calendar)
        guard first <= date else { return nil }
        // Look back in widening steps: going straight to the start would walk a frequent rule's whole history.
        for days in [1.0, 35, 400, 4_000] {
            let from = date.addingTimeInterval(-days * 86_400)
            guard from > first else { break }
            let found = occurrences(start: start, rule: rule, calendar: calendar, from: from, through: date, limit: .max)
            if let last = found.last { return last }
        }
        return occurrences(start: start, rule: rule, calendar: calendar, from: first, through: date, limit: .max).last
    }

    private static func elapsedSeries(
        step: TimeInterval, start: LocalDateTime, end: RecurrenceRule.End,
        calendar: Calendar, from: Date, through: Date, limit: Int
    ) -> [Occurrence] {
        let first = start.date(in: calendar)
        var index = from > first ? Int((from.timeIntervalSince(first) / step).rounded(.up)) : 0
        var result: [Occurrence] = []
        while result.count < limit {
            if case .afterOccurrences(let count) = end, index >= count { break }
            let date = first.addingTimeInterval(TimeInterval(index) * step)
            guard date <= through else { break }
            let local = LocalDateTime(date, calendar: calendar)
            if case .onDate(let last) = end, local.localDate > last { break }
            if date >= from { result.append(Occurrence(index: index, local: local, date: date)) }
            index += 1
        }
        return result
    }

    private static func daySeries(
        start: LocalDateTime, rule: RecurrenceRule, calendar: Calendar, from: Date, through: Date, limit: Int
    ) -> [Occurrence] {
        // A wall-clock day only names instants within a day of itself, so days outside this range are counted
        // without resolving them against the calendar.
        let earliestDay = LocalDate(from, calendar: calendar).adding(days: -1)
        let latestDay = LocalDate(through, calendar: calendar).adding(days: 1)
        let firstDay = start.localDate
        var result: [Occurrence] = []
        var index = 0

        /// Records `day` as the next occurrence; returns false once the series is exhausted.
        func visit(_ day: LocalDate) -> Bool {
            if case .afterOccurrences(let count) = rule.end, index >= count { return false }
            if case .onDate(let last) = rule.end, day > last { return false }
            if day > latestDay { return false }
            defer { index += 1 }
            guard day >= earliestDay else { return true }
            // The first day is the start itself, which may be the second run through a repeated hour.
            let local = day == firstDay ? start : LocalDateTime(day, hour: start.hour, minute: start.minute)
            let date = local.date(in: calendar)
            if date > through { return false }
            if date >= from { result.append(Occurrence(index: index, local: local, date: date)) }
            return result.count < limit
        }

        switch rule.frequency {
        case .days(let interval):
            let step = max(1, interval)
            // Every step is one occurrence, so we can jump close to `from` and keep the index exact.
            var k = max(0, firstDay.days(to: earliestDay) / step - 1)
            index = k
            while visit(firstDay.adding(days: k * step)) { k += 1 }

        case .weeks(let interval, let on):
            let step = max(1, interval)
            let chosen = on.isEmpty ? WeekdaySet([firstDay.weekday]) : on
            let firstWeekday = rule.weekStart?.rawValue ?? calendar.firstWeekday
            let weekStart = firstDay.adding(days: -((firstDay.weekday.rawValue - firstWeekday + 7) % 7))
            periods: for period in 0..<maxPeriods {
                let base = weekStart.adding(days: period * step * 7)
                for offset in 0..<7 {
                    let candidate = base.adding(days: offset)
                    guard candidate >= firstDay, chosen.contains(candidate.weekday) else { continue }
                    if !visit(candidate) { break periods }
                }
            }

        case .months(let interval, let pattern):
            let step = max(1, interval)
            let firstMonth = firstDay.year * 12 + firstDay.month - 1
            for period in 0..<maxPeriods {
                let monthIndex = firstMonth + period * step
                let year = monthIndex / 12
                let month = monthIndex % 12 + 1
                guard let dayOfMonth = Self.day(of: pattern, year: year, month: month) else { continue }
                let candidate = LocalDate(year: year, month: month, day: dayOfMonth)
                if candidate >= firstDay, !visit(candidate) { break }
            }

        case .years(let interval):
            let step = max(1, interval)
            for period in 0..<maxPeriods {
                let year = firstDay.year + period * step
                let candidate = LocalDate(
                    year: year, month: firstDay.month,
                    day: min(firstDay.day, LocalDate.daysInMonth(year: year, month: firstDay.month)))
                if !visit(candidate) { break }
            }

        case .minutes, .hours:
            break
        }
        return result
    }

    /// The day of `month` that `pattern` picks, or nil when the month has no such day.
    static func day(of pattern: RecurrenceRule.MonthlyPattern, year: Int, month: Int) -> Int? {
        let length = LocalDate.daysInMonth(year: year, month: month)
        switch pattern {
        case .day(let day):
            return min(max(1, day), length)
        case .lastDay:
            return length
        case .weekday(let weekday, let ordinal):
            let firstOfMonth = LocalDate(year: year, month: month, day: 1).weekday
            let first = 1 + (weekday.rawValue - firstOfMonth.rawValue + 7) % 7
            if (-5 ... -1).contains(ordinal) {
                // Counting back from the last one: -2 is the second to last, a week before it.
                let day = first + (length - first) / 7 * 7 + (ordinal + 1) * 7
                return day >= 1 ? day : nil
            }
            let day = first + (ordinal - 1) * 7
            return (1...5).contains(ordinal) && day <= length ? day : nil
        }
    }
}
