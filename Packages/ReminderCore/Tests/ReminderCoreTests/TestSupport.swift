import Foundation
@testable import ReminderCore

/// New York, because its daylight-saving changes give the tests real gaps and repeats:
/// clocks jump forward on 2026-03-08 and fall back on 2026-11-01.
let newYork = Calendar.reminders(timeZone: TimeZone(identifier: "America/New_York")!, firstWeekday: 1)

func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> LocalDateTime {
    LocalDateTime(year: year, month: month, day: day, hour: hour, minute: minute)
}

/// That wall-clock time in New York.
func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
    local(year, month, day, hour, minute).date(in: newYork)
}

func utc(_ iso8601: String) -> Date {
    ISO8601DateFormatter().date(from: iso8601)!
}
