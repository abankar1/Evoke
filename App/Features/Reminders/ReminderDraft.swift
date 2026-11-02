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

    private let timeZoneID: String?

    init(spec: ReminderSpec, calendar: Calendar, now: Date = .now) {
        title = spec.title
        notes = spec.notes
        categoryID = spec.categoryID
        alertStyle = spec.alertStyle
        soundID = spec.soundID
        snoozeMinutes = spec.snoozeMinutes
        timing = .none
        if case .location(let location) = spec.trigger {
            timing = .place
            place = location
        }
        if case .time(let trigger) = spec.trigger {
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
        updated.notes = notes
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
}

enum SnoozeChoice {
    /// The lengths offered wherever a reminder can be snoozed.
    static let quickMinutes = [1, 5, 10, 15, 30, 60, 120]
}
