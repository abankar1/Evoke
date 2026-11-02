import CoreLocation
import EventKit
import Foundation
import ReminderCore

/// One reminder from Apple's Reminders, ready to bring in.
struct ImportCandidate: Hashable, Sendable, Identifiable {
    var id: String
    var listName: String
    var spec: ReminderSpec
}

/// Reads Apple's Reminders. Nothing there is changed: importing makes copies.
struct RemindersImporter {
    enum Failure: Error {
        case accessDenied
    }

    private let store = EKEventStore()

    func requestAccess() async throws {
        guard try await store.requestFullAccessToReminders() else { throw Failure.accessDenied }
    }

    /// Everything still to do, across all lists.
    func candidates(morningHour: Int) async -> [ImportCandidate] {
        let calendars = store.calendars(for: .reminder)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let calendar = Calendar.reminders()
                let candidates = (reminders ?? []).map { reminder in
                    ImportCandidate(
                        id: reminder.calendarItemIdentifier, listName: reminder.calendar?.title ?? "Reminders",
                        spec: ReminderImportMapper.spec(from: reminder, calendar: calendar, morningHour: morningHour))
                }
                continuation.resume(returning: candidates)
            }
        }
    }
}

enum ReminderImportMapper {
    static func spec(from reminder: EKReminder, calendar: Calendar, morningHour: Int) -> ReminderSpec {
        ReminderSpec(
            title: reminder.title ?? "Reminder", notes: reminder.notes ?? "",
            trigger: trigger(from: reminder, calendar: calendar, morningHour: morningHour))
    }

    private static func trigger(from reminder: EKReminder, calendar: Calendar, morningHour: Int) -> ReminderTrigger {
        let alarms = reminder.alarms ?? []
        if let location = alarms.lazy.compactMap(location(from:)).first {
            return .location(location)
        }
        guard let start = start(of: reminder, calendar: calendar, morningHour: morningHour) else { return .none }
        let preAlarms = alarms.compactMap { alarm -> Int? in
            alarm.relativeOffset < 0 ? Int(-alarm.relativeOffset / 60) : nil
        }
        return .time(TimeTrigger(
            start: start, recurrence: reminder.recurrenceRules?.first.flatMap { rule(from: $0, start: start) },
            preAlarmMinutes: preAlarms))
    }

    /// The due date, or failing that a fixed alarm. A date with no time is treated as that morning.
    private static func start(of reminder: EKReminder, calendar: Calendar, morningHour: Int) -> LocalDateTime? {
        if let due = reminder.dueDateComponents, let year = due.year, let month = due.month, let day = due.day {
            return LocalDateTime(year: year, month: month, day: day, hour: due.hour ?? morningHour, minute: due.minute ?? 0)
        }
        let fixed = reminder.alarms?.lazy.compactMap(\.absoluteDate).first
        return fixed.map { LocalDateTime($0, calendar: calendar) }
    }

    private static func location(from alarm: EKAlarm) -> LocationTrigger? {
        guard alarm.proximity != .none, let place = alarm.structuredLocation, let position = place.geoLocation else { return nil }
        return LocationTrigger(
            latitude: position.coordinate.latitude, longitude: position.coordinate.longitude,
            radius: place.radius > 0 ? place.radius : 200, placeName: place.title ?? "Place",
            onArrive: alarm.proximity == .enter, onLeave: alarm.proximity == .leave)
    }

    /// Nil for a pattern this app has no way to say, which then doesn't repeat.
    static func rule(from rule: EKRecurrenceRule, start: LocalDateTime) -> RecurrenceRule? {
        let interval = max(1, rule.interval)
        let frequency: RecurrenceRule.Frequency?
        switch rule.frequency {
        case .daily:
            frequency = .days(interval: interval)
        case .weekly:
            let days = (rule.daysOfTheWeek ?? []).compactMap { Weekday(rawValue: $0.dayOfTheWeek.rawValue) }
            frequency = .weeks(interval: interval, on: WeekdaySet(days))
        case .monthly:
            frequency = monthly(from: rule, interval: interval, start: start)
        case .yearly:
            frequency = .years(interval: interval)
        @unknown default:
            frequency = nil
        }
        guard let frequency else { return nil }
        return RecurrenceRule(frequency, end: end(of: rule, start: start))
    }

    private static func monthly(from rule: EKRecurrenceRule, interval: Int, start: LocalDateTime) -> RecurrenceRule.Frequency? {
        if let day = rule.daysOfTheMonth?.first?.intValue {
            return .months(interval: interval, on: day == -1 ? .lastDay : .day(day))
        }
        if let first = rule.daysOfTheWeek?.first, let weekday = Weekday(rawValue: first.dayOfTheWeek.rawValue) {
            let ordinal = first.weekNumber != 0 ? first.weekNumber : rule.setPositions?.first?.intValue ?? 0
            return ordinal == 0 ? nil : .months(interval: interval, on: .weekday(weekday, ordinal: ordinal))
        }
        return .months(interval: interval, on: .day(start.day))
    }

    private static func end(of rule: EKRecurrenceRule, start: LocalDateTime) -> RecurrenceRule.End {
        guard let end = rule.recurrenceEnd else { return .never }
        if end.occurrenceCount > 0 { return .afterOccurrences(end.occurrenceCount) }
        return end.endDate.map { .onDate(LocalDate($0, calendar: Calendar.reminders())) } ?? .never
    }
}
