import Foundation

/// Plain-English summaries of schedules, for the editor, list rows and shared text.
public enum RuleDescriber {
    private static let shortNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let longNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    /// Negative ordinals count back from the month's last such weekday, the way the engine reads them.
    private static let ordinals = [
        1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 5: "5th",
        -1: "last", -2: "second-to-last", -3: "third-to-last", -4: "fourth-to-last", -5: "fifth-to-last",
    ]

    public static func describe(_ rule: RecurrenceRule?, start: LocalDateTime) -> String {
        guard let rule else { return "Does not repeat" }
        var text: String
        switch rule.frequency {
        case .minutes(let interval):
            text = interval == 1 ? "Every minute" : "Every \(interval) minutes"
        case .hours(let interval):
            text = interval == 1 ? "Every hour" : "Every \(interval) hours"
        case .days(let interval):
            text = interval == 1 ? "Every day" : "Every \(interval) days"
        case .weeks(let interval, let on):
            let days = on.isEmpty ? WeekdaySet([start.localDate.weekday]) : on
            let names = days.days.map { shortNames[$0.rawValue - 1] }.joined(separator: ", ")
            if interval != 1 {
                text = "Every \(interval) weeks on \(names)"
            } else if days == .everyDay {
                text = "Every day"
            } else if days == .weekdays {
                text = "Every weekday"
            } else if days == .weekend {
                text = "Every weekend"
            } else {
                text = "Weekly on \(names)"
            }
        case .months(let interval, let pattern):
            let on = switch pattern {
            case .day(let day): "day \(day)"
            case .lastDay: "the last day"
            case .weekday(let weekday, let ordinal):
                "the \(ordinals[ordinal] ?? "last") \(longNames[weekday.rawValue - 1])"
            }
            text = interval == 1 ? "Monthly on \(on)" : "Every \(interval) months on \(on)"
        case .years(let interval):
            text = interval == 1 ? "Every year" : "Every \(interval) years"
        }
        switch rule.end {
        case .never: break
        case .afterOccurrences(let count): text += count == 1 ? ", once" : ", \(count) times"
        case .onDate(let last): text += ", until \(last)"
        }
        return text
    }

    /// "45 min", "1 hr 30 min", "2 days".
    public static func duration(minutes: Int) -> String {
        if minutes > 0, minutes % 1_440 == 0 {
            let days = minutes / 1_440
            return days == 1 ? "1 day" : "\(days) days"
        }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    public static func describe(_ nag: Nag) -> String {
        "Every \(duration(minutes: nag.intervalMinutes)) for up to \(duration(minutes: nag.maxDurationMinutes))"
    }

    /// What keeps `nag` from running as it's set, or nil if nothing does.
    public static func limit(of nag: Nag, asAlarm: Bool, budget: PlannerBudget = PlannerBudget()) -> String? {
        let spacing = budget.nagSpacing(for: nag, asAlarm: asAlarm)
        let held = budget.nagsHeldAhead(asAlarm: asAlarm)
        var parts: [String] = []
        if spacing > nag.intervalMinutes {
            parts.append("Alarms can't nag more often than every \(duration(minutes: spacing)).")
        }
        if nag.maxDurationMinutes / spacing > held {
            let time = duration(minutes: held * spacing)
            parts.append(asAlarm
                ? "Only \(held) alarms can wait at a time, so these stop after about \(time) unless you open the app to line up more."
                : "iOS holds only \(budget.notifications) alerts at a time across all your reminders. After about \(time) you'll be asked to open the app to line up the rest.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    public static func describe(_ dayMinder: DayMinder, start: LocalDateTime) -> String {
        func clock(_ time: LocalDateTime) -> String { String(format: "%02d:%02d", time.hour, time.minute) }
        // Says what the slots really are, since the interval has a floor and the number of alerts a ceiling.
        let every = max(DayMinder.minimumInterval, dayMinder.everyMinutes)
        let offsets = dayMinder.slotOffsets
        let text = "From \(clock(start)) every \(duration(minutes: every)) "
        let last = offsets.last ?? 0
        if offsets.count == DayMinder.maximumAlerts, last + every <= min(dayMinder.durationMinutes, 24 * 60 - 1) {
            return text + "until \(clock(start.adding(minutes: last))) (\(offsets.count) alerts, the most allowed)"
        }
        return text + "for \(duration(minutes: dayMinder.durationMinutes)) (\(offsets.count) alerts)"
    }
}

/// The text form of a reminder, for Mail, Messages, printing and AirDrop.
public enum ShareFormatter {
    public static func text(
        for reminder: ReminderSpec, categoryName: String? = nil, calendar: Calendar, locale: Locale
    ) -> String {
        var lines = [reminder.title.isEmpty ? "Reminder" : reminder.title]
        switch reminder.trigger {
        case .none:
            break
        case .time(let trigger):
            let pinned = trigger.resolvedCalendar(calendar)
            let style = Date.FormatStyle(
                date: .complete, time: .shortened, locale: locale, calendar: pinned, timeZone: pinned.timeZone)
            lines.append("When: \(trigger.start.date(in: pinned).formatted(style))")
            if trigger.recurrence != nil {
                lines.append("Repeats: \(RuleDescriber.describe(trigger.recurrence, start: trigger.start))")
            }
            if let dayMinder = trigger.dayMinder {
                lines.append("DayMinder: \(RuleDescriber.describe(dayMinder, start: trigger.start))")
            } else if let nag = trigger.nag {
                lines.append("Nag: \(RuleDescriber.describe(nag))")
            }
            let preAlarms = trigger.preAlarmMinutes.filter { $0 > 0 }.sorted(by: >)
            if !preAlarms.isEmpty {
                let times = preAlarms.map { RuleDescriber.duration(minutes: $0) }.joined(separator: ", ")
                lines.append("Pre-alarms: \(times) before")
            }
        case .location(let location):
            let action = location.onArrive && location.onLeave
                ? "Arriving at or leaving" : location.onLeave ? "Leaving" : "Arriving at"
            lines.append("Where: \(action) \(location.placeName)")
        }
        if let categoryName { lines.append("Category: \(categoryName)") }
        let notes = NotesChecklist.shareText(reminder.notes).trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { lines += ["", notes] }
        return lines.joined(separator: "\n")
    }
}
