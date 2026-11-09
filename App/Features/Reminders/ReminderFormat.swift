import Foundation
import ReminderCore

/// The words shown for a reminder in the list.
enum ReminderFormat {
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow, \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday, \(time)"
        }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = sameYear
            ? date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : date.formatted(.dateTime.day().month(.abbreviated).year())
        return "\(day), \(time)"
    }

    static func subtitle(for row: ReminderList.Row, now: Date) -> String {
        let status = row.status
        var parts: [String] = []
        switch status.section {
        case .due:
            parts.append(status.occurrence.map { when($0.date, now: now) } ?? "Due")
        case .today, .upcoming:
            if let date = status.nextDate {
                parts.append(status.snoozedUntil == date ? "Snoozed until \(when(date, now: now))" : when(date, now: now))
            }
        case .location:
            if case .location(let place) = row.reminder.trigger { parts.append(description(of: place)) }
        case .noDate:
            if let preview = NotesChecklist.preview(row.reminder.notes) { parts.append(preview) }
        case .done:
            if let date = row.doneAt { parts.append("Done \(when(date, now: now))") }
            if let occurrence = row.doneOccurrence {
                parts.append("Was due \(when(occurrence.date(in: Calendar.reminders()), now: now))")
            }
        }
        if status.section != .done, case .time(let trigger) = row.reminder.trigger, trigger.recurrence != nil {
            parts.append(RuleDescriber.describe(trigger.recurrence, start: trigger.start))
        }
        return parts.joined(separator: " · ")
    }

    static func description(of place: LocationTrigger) -> String {
        let action = place.onArrive && place.onLeave ? "Arriving at or leaving" : place.onLeave ? "Leaving" : "Arriving at"
        return "\(action) \(place.placeName)"
    }
}

extension ReminderStatus.Section {
    var title: String {
        switch self {
        case .due: "Due"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .location: "Location"
        case .noDate: "No Date"
        case .done: "Done"
        }
    }
}
