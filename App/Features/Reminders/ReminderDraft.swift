import Foundation
import ReminderCore

/// A reminder as the editor sees it: flat fields rather than a nested trigger, so each can bind to a control.
struct ReminderDraft {
    enum Timing: String, CaseIterable, Identifiable {
        case time = "Time"
        case place = "Place"
        case none = "No Alert"

        var id: String { rawValue }
    }

    var title: String
    var notes: String
    var categoryID: UUID?
    var alertStyle: AlertStyle
    var soundID: String
    var snoozeMinutes: Int
    var timing: Timing
    var place: LocationTrigger?
    var when: Date
    var recurrence: RecurrenceRule?
    var preAlarmMinutes: [Int]
    var nag: Nag?
    var dayMinder: DayMinder?
    /// Typed in the checklist's Add Item field without pressing Return. Saving still keeps it.
    var newChecklistItem = ""

    private let timeZoneID: String?
    /// The trigger as the editor first showed it. Saving compares against this, so a schedule left alone keeps the
    /// reminder's own, even when it was shown from a later repeat.
    private let shownTrigger: ReminderTrigger

    /// `shownFrom`, when given, is how the editor shows a time trigger: for a repeating reminder, starting at the
    /// repeat it's on rather than the day it was first set.
    init(spec: ReminderSpec, calendar: Calendar, shownFrom: TimeTrigger? = nil, now: Date = .now) {
        title = spec.title
        notes = spec.notes
        categoryID = spec.categoryID
        alertStyle = spec.alertStyle
        soundID = spec.soundID
        snoozeMinutes = spec.snoozeMinutes
        timing = .none
        var shown = spec.trigger
        if let shownFrom, case .time = spec.trigger { shown = .time(shownFrom) }
        shownTrigger = shown
        if case .location(let location) = spec.trigger {
            timing = .place
            place = location
        }
        if case .time(let trigger) = shown {
            timing = .time
            when = trigger.start.date(in: trigger.resolvedCalendar(calendar))
            recurrence = trigger.recurrence
            preAlarmMinutes = trigger.preAlarmMinutes
            nag = trigger.nag
            dayMinder = trigger.dayMinder
            timeZoneID = trigger.timeZoneID
        } else {
            when = Self.suggestedTime(after: now)
            recurrence = nil
            preAlarmMinutes = []
            nag = nil
            dayMinder = nil
            timeZoneID = nil
        }
    }

    var hasTime: Bool {
        get { timing == .time }
        set { timing = newValue ? .time : .none }
    }

    /// An hour from now, on the next five minutes.
    static func suggestedTime(after now: Date) -> Date {
        let step: TimeInterval = 300
        return Date(timeIntervalSinceReferenceDate: ((now.timeIntervalSinceReferenceDate + 3_600) / step).rounded(.up) * step)
    }

    /// `spec` with the draft's values. An untouched schedule comes back identical, which matters because
    /// changing a reminder's trigger clears its history.
    func applied(to spec: ReminderSpec, calendar: Calendar) -> ReminderSpec {
        var updated = spec
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = notesWithNewItem
        updated.categoryID = categoryID
        updated.alertStyle = alertStyle
        updated.soundID = soundID
        updated.snoozeMinutes = snoozeMinutes
        switch timing {
        case .time:
            var pinned = calendar
            if let timeZoneID, let zone = TimeZone(identifier: timeZoneID) { pinned.timeZone = zone }
            updated.trigger = .time(TimeTrigger(
                start: LocalDateTime(when, calendar: pinned), timeZoneID: timeZoneID, recurrence: recurrence,
                preAlarmMinutes: preAlarmMinutes, nag: nag, dayMinder: dayMinder))
        case .place:
            updated.trigger = place.map { .location($0) } ?? .none
        case .none:
            updated.trigger = .none
        }
        return updated
    }

    /// The draft's changes laid over `current`, the reminder as it's stored now, for an editor that opened on
    /// `original`. Whatever the editor left alone keeps what happened to it meanwhile, such as being marked done
    /// or having checklist items ticked from an alert.
    ///
    /// A new time or repeat replaces the stored schedule with the one shown, which for a repeating reminder starts
    /// at the repeat it's on, so the ones already done stay done. New pre-alarms, nags or DayMinder alone keep the
    /// stored start, and with it what's snoozed or moved.
    func applied(to current: ReminderSpec, openedAs original: ReminderSpec, calendar: Calendar) -> ReminderSpec {
        let edited = applied(to: original, calendar: calendar)
        var merged = current
        if edited.title != original.title { merged.title = edited.title }
        if edited.notes != original.notes { merged.notes = edited.notes }
        if edited.categoryID != original.categoryID { merged.categoryID = edited.categoryID }
        if edited.alertStyle != original.alertStyle { merged.alertStyle = edited.alertStyle }
        if edited.soundID != original.soundID { merged.soundID = edited.soundID }
        if edited.snoozeMinutes != original.snoozeMinutes { merged.snoozeMinutes = edited.snoozeMinutes }
        guard edited.trigger != shownTrigger else { return merged }
        if edited.trigger.schedule == shownTrigger.schedule,
           case .time(var stored) = current.trigger, case .time(let new) = edited.trigger {
            stored.preAlarmMinutes = new.preAlarmMinutes
            stored.nag = new.nag
            stored.dayMinder = new.dayMinder
            merged.trigger = .time(stored)
        } else {
            merged.trigger = edited.trigger
        }
        return merged
    }

    private var notesWithNewItem: String {
        let text = newChecklistItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, NotesChecklist.isChecklist(notes) else { return notes }
        return NotesChecklist.notes(from: NotesChecklist.items(notes) + [ChecklistItem(text: text, isChecked: false)])
    }

    /// Keeps the repeat in step when the start moves. A weekly or monthly repeat picked from the old start's
    /// weekday or day of the month would otherwise skip the new start, and an end the start has now passed would
    /// leave nothing to alert. A repeat set up some other way is left as it is.
    mutating func moveStart(from old: LocalDateTime, to new: LocalDateTime) {
        guard var rule = recurrence, old != new else { return }
        switch rule.frequency {
        case .weeks(let interval, let days) where days == [old.localDate.weekday]:
            rule.frequency = .weeks(interval: interval, on: [new.localDate.weekday])
        case .months(let interval, let pattern):
            if let moved = Self.monthlyPattern(pattern, movedFrom: old, to: new) {
                rule.frequency = .months(interval: interval, on: moved)
            }
        default:
            break
        }
        if case .onDate(let last) = rule.end, last < new.localDate {
            rule.end = .onDate(new.localDate)
        }
        recurrence = rule
    }

    /// The same kind of match for the new start: its day, its weekday in the same place in the month, or the
    /// last day. Its day of the month when the new start has no such match. Nil if `pattern` didn't come from
    /// the old start.
    private static func monthlyPattern(
        _ pattern: RecurrenceRule.MonthlyPattern, movedFrom old: LocalDateTime, to new: LocalDateTime
    ) -> RecurrenceRule.MonthlyPattern? {
        guard RecurrenceRule.MonthlyPattern.choices(for: old).contains(pattern) else { return nil }
        let choices = RecurrenceRule.MonthlyPattern.choices(for: new)
        let match: RecurrenceRule.MonthlyPattern? = switch pattern {
        case .day: nil
        case .lastDay: choices.first { $0 == .lastDay }
        case .weekday(_, let ordinal):
            choices.first {
                guard case .weekday(_, let newOrdinal) = $0 else { return false }
                return (newOrdinal < 0) == (ordinal < 0)
            }
        }
        return match ?? .day(new.day)
    }
}

enum SnoozeChoice {
    /// The lengths offered wherever a reminder can be snoozed.
    static let quickMinutes = [1, 5, 10, 15, 30, 60, 120]
}
