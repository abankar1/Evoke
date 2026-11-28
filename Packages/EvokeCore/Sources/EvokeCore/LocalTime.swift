import Foundation

/// Day of the week, numbered like `Calendar` (1 = Sunday … 7 = Saturday).
public enum Weekday: Int, CaseIterable, Codable, Hashable, Sendable, Comparable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The weekday `days` later (or earlier, when negative).
    public func advanced(by days: Int) -> Weekday {
        Weekday(rawValue: ((rawValue - 1 + days) % 7 + 7) % 7 + 1)!
    }
}

/// A set of weekdays. Encodes as a sorted array so backups are byte-for-byte deterministic.
public struct WeekdaySet: Hashable, Sendable, Sequence, ExpressibleByArrayLiteral {
    private var mask: UInt8 = 0

    public init() {}

    public init<S: Sequence>(_ days: S) where S.Element == Weekday {
        for day in days { insert(day) }
    }

    public init(arrayLiteral days: Weekday...) {
        self.init(days)
    }

    public static let everyDay = WeekdaySet(Weekday.allCases)
    public static let weekdays: WeekdaySet = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekend: WeekdaySet = [.saturday, .sunday]

    public var days: [Weekday] { Weekday.allCases.filter { contains($0) } }
    public var isEmpty: Bool { mask == 0 }
    public var count: Int { mask.nonzeroBitCount }

    public func contains(_ day: Weekday) -> Bool { mask & Self.bit(day) != 0 }
    public mutating func insert(_ day: Weekday) { mask |= Self.bit(day) }
    public mutating func remove(_ day: Weekday) { mask &= ~Self.bit(day) }

    /// Every day moved by `days`, for time slots that cross midnight.
    public func shifted(by days: Int) -> WeekdaySet {
        WeekdaySet(self.days.map { $0.advanced(by: days) })
    }

    public func makeIterator() -> IndexingIterator<[Weekday]> { days.makeIterator() }

    private static func bit(_ day: Weekday) -> UInt8 { 1 << UInt8(day.rawValue - 1) }
}

extension WeekdaySet: Codable {
    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Weekday].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(days)
    }
}

/// A calendar day with no time zone. Day arithmetic is plain integer maths on the proleptic Gregorian calendar,
/// so a daylight-saving change can never move a day.
public struct LocalDate: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `calendar`'s time zone.
    public init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// The day `dayNumber` days after 1970-01-01 (Howard Hinnant's civil_from_days).
    public init(dayNumber: Int) {
        let z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        self.init(
            year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0),
            month: month,
            day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1)
    }

    /// Days since 1970-01-01 (Howard Hinnant's days_from_civil).
    public var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    public var weekday: Weekday {
        // 1970-01-01 was a Thursday.
        Weekday.thursday.advanced(by: dayNumber)
    }

    public func adding(days: Int) -> LocalDate { LocalDate(dayNumber: dayNumber + days) }

    public func days(to other: LocalDate) -> Int { other.dayNumber - dayNumber }

    public static func isLeapYear(_ year: Int) -> Bool { (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// The first moment of the day in `calendar`'s time zone (midnight, unless a time-zone change skips it).
    public func startOfDay(in calendar: Calendar) -> Date {
        let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
            ?? Date(timeIntervalSince1970: TimeInterval(dayNumber) * 86_400)
        return calendar.startOfDay(for: noon)
    }

    public static func < (a: LocalDate, b: LocalDate) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

/// A wall-clock date and time with no time zone ("floating"). It names an instant only against a calendar, so a
/// 9:00 reminder stays at 9:00 when the phone changes time zone.
public struct LocalDateTime: Hashable, Sendable, Comparable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int
    public var hour: Int
    public var minute: Int
    /// When the clocks go back, the times just before the change come round twice. This marks the second time
    /// round, so that an hourly reminder's 1:00 before the change and its 1:00 after it are told apart.
    public var isSecondInstance: Bool

    public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, isSecondInstance: Bool = false) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.isSecondInstance = isSecondInstance
    }

    public init(_ date: LocalDate, hour: Int, minute: Int) {
        self.init(year: date.year, month: date.month, day: date.day, hour: hour, minute: minute)
    }

    /// The wall-clock time of `date` in `calendar`'s time zone (seconds dropped), marked as the second instance when
    /// `date` is in the second run through a repeated stretch of time.
    public init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        self.init(
            year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1,
            hour: parts.hour ?? 0, minute: parts.minute ?? 0)
        // Only a time shortly after the clocks went back can be a repeat, so most dates skip the slower check.
        let zone = calendar.timeZone
        guard zone.secondsFromGMT(for: date.addingTimeInterval(-3 * 3_600)) > zone.secondsFromGMT(for: date) else { return }
        // The first instance of this wall-clock time is a minute or more before `date`, so `date` is the second.
        isSecondInstance = self.date(in: calendar) < date.addingTimeInterval(-60)
    }

    public var localDate: LocalDate { LocalDate(year: year, month: month, day: day) }

    /// The instant this time names in `calendar`'s time zone. A time skipped by a daylight-saving jump resolves to
    /// the end of the gap (02:30 → 03:00); a repeated time resolves to its first instance, or to its second when it
    /// is marked as that.
    public func date(in calendar: Calendar) -> Date {
        let dayStart = localDate.startOfDay(in: calendar)
        let found = calendar.nextDate(
            after: dayStart.addingTimeInterval(-1),
            matching: DateComponents(hour: hour, minute: minute, second: 0),
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward)
        let zone = calendar.timeZone
        guard let found, LocalDate(found, calendar: calendar) == localDate else {
            // When the clocks skip only part of an hour (Lord Howe Island goes 2:00 → 2:30), Foundation jumps a whole
            // day ahead, so the end of the gap is taken from the clock change itself.
            if let change = zone.nextDaylightSavingTimeTransition(after: dayStart.addingTimeInterval(-1)),
               LocalDate(change, calendar: calendar) == localDate {
                return change
            }
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
                ?? dayStart
        }
        guard isSecondInstance, let change = zone.nextDaylightSavingTimeTransition(after: found) else { return found }
        // Foundation's own option for the second instance gets half-hour changes wrong, so step past the change by
        // however far the clocks went back, as long as this time really does come round again.
        let second = found.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: found) - zone.secondsFromGMT(for: change)))
        return second > found && second >= change ? second : found
    }

    /// Wall-clock arithmetic: 23:30 plus 45 minutes is 00:15 the next day, whatever the time zone does.
    public func adding(minutes: Int) -> LocalDateTime {
        let total = hour * 60 + minute + minutes
        let dayShift = total >= 0 ? total / 1_440 : (total - 1_439) / 1_440
        let minuteOfDay = total - dayShift * 1_440
        return LocalDateTime(localDate.adding(days: dayShift), hour: minuteOfDay / 60, minute: minuteOfDay % 60)
    }

    public static func < (a: LocalDateTime, b: LocalDateTime) -> Bool {
        // The second run through a repeated hour comes after all of the first, but before the next hour.
        (a.year, a.month, a.day, a.hour, a.isSecondInstance ? 1 : 0, a.minute)
            < (b.year, b.month, b.day, b.hour, b.isSecondInstance ? 1 : 0, b.minute)
    }

    /// Also the key an occurrence is stored and scheduled under, so the second instance needs a different one.
    public var description: String {
        String(format: "%04d-%02d-%02dT%02d:%02d", year, month, day, hour, minute) + (isSecondInstance ? " (2nd)" : "")
    }
}

extension LocalDateTime: Codable {
    private enum CodingKeys: String, CodingKey {
        case year, month, day, hour, minute, isSecondInstance
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            year: try container.decode(Int.self, forKey: .year),
            month: try container.decode(Int.self, forKey: .month),
            day: try container.decode(Int.self, forKey: .day),
            hour: try container.decode(Int.self, forKey: .hour),
            minute: try container.decode(Int.self, forKey: .minute),
            isSecondInstance: try container.decodeIfPresent(Bool.self, forKey: .isSecondInstance) ?? false)
    }

    /// The marker is written only when set, so data saved before it existed reads the same and nearly every time
    /// saved now encodes exactly as it did before.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(year, forKey: .year)
        try container.encode(month, forKey: .month)
        try container.encode(day, forKey: .day)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        if isSecondInstance { try container.encode(true, forKey: .isSecondInstance) }
    }
}

extension Calendar {
    /// The Gregorian calendar the engine works in. Reminder times are Gregorian wall-clock values, so the app must
    /// pass this (not `Calendar.current`, which may be Buddhist, Hebrew, …) whenever it talks to the engine.
    public static func reminders(
        timeZone: TimeZone = .current,
        firstWeekday: Int = Calendar.current.firstWeekday
    ) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = firstWeekday
        return calendar
    }
}
