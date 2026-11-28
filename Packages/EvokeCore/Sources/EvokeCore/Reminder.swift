import Foundation

/// How an alert reaches the user.
public enum AlertStyle: String, Codable, Sendable, CaseIterable {
    /// A notification banner with action buttons. Silent in Silent mode and held back by Focus.
    case notification
    /// An AlarmKit alarm: rings through Silent mode and Focus, full screen on the Lock Screen.
    case alarm
}

public enum SoundID {
    /// The app's own default sound. The app decides which one that is, so reminders saved with this follow it.
    public static let appDefault = "default"
    /// The system's default notification or alarm sound.
    public static let system = "system"
}

/// Nag-Me: after a reminder fires, alert again every `intervalMinutes` until it is marked done or
/// `maxDurationMinutes` have passed, whichever comes first.
public struct Nag: Hashable, Codable, Sendable {
    public var intervalMinutes: Int
    public var maxDurationMinutes: Int

    public init(intervalMinutes: Int, maxDurationMinutes: Int) {
        self.intervalMinutes = max(1, intervalMinutes)
        self.maxDurationMinutes = max(self.intervalMinutes, maxDurationMinutes)
    }
}

/// DayMinder: from the reminder's time, alert every `everyMinutes` for `durationMinutes`
/// (e.g. 9:00 every 45 minutes for 8 hours), on each day the reminder occurs.
public struct DayMinder: Hashable, Codable, Sendable {
    public static let minimumInterval = 5
    public static let maximumAlerts = 48

    public var everyMinutes: Int
    public var durationMinutes: Int

    public init(everyMinutes: Int, durationMinutes: Int) {
        self.everyMinutes = everyMinutes
        self.durationMinutes = durationMinutes
    }

    /// Minutes after the reminder's time at which it alerts, starting with 0. Capped at
    /// `maximumAlerts`, since each one becomes a scheduled request.
    public var slotOffsets: [Int] {
        let every = max(Self.minimumInterval, everyMinutes)
        let duration = min(max(0, durationMinutes), 24 * 60 - 1)
        return Array(stride(from: 0, through: duration, by: every).prefix(Self.maximumAlerts))
    }
}

/// Alert on arriving at and/or leaving a place.
public struct LocationTrigger: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// Metres.
    public var radius: Double
    public var placeName: String
    public var onArrive: Bool
    public var onLeave: Bool
    /// Alert every time, rather than only the first time.
    public var repeats: Bool

    public init(
        latitude: Double, longitude: Double, radius: Double, placeName: String,
        onArrive: Bool = true, onLeave: Bool = false, repeats: Bool = false
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
        self.placeName = placeName
        self.onArrive = onArrive
        self.onLeave = onLeave
        self.repeats = repeats
    }
}

public struct TimeTrigger: Hashable, Codable, Sendable {
    /// The first occurrence; later ones keep its wall-clock time.
    public var start: LocalDateTime
    /// Pins the reminder to a time zone. Nil (the default) follows the phone's current time zone.
    public var timeZoneID: String?
    public var recurrence: RecurrenceRule?
    /// Extra alerts this many minutes before each occurrence.
    public var preAlarmMinutes: [Int]
    /// Ignored when `dayMinder` is set, which already repeats through the day.
    public var nag: Nag?
    public var dayMinder: DayMinder?

    public init(
        start: LocalDateTime, timeZoneID: String? = nil, recurrence: RecurrenceRule? = nil,
        preAlarmMinutes: [Int] = [], nag: Nag? = nil, dayMinder: DayMinder? = nil
    ) {
        self.start = start
        self.timeZoneID = timeZoneID
        self.recurrence = recurrence
        self.preAlarmMinutes = preAlarmMinutes
        self.nag = nag
        self.dayMinder = dayMinder
    }

    /// `calendar` in this trigger's pinned time zone, if it has one.
    public func resolvedCalendar(_ calendar: Calendar) -> Calendar {
        guard let timeZoneID, let zone = TimeZone(identifier: timeZoneID) else { return calendar }
        var pinned = calendar
        pinned.timeZone = zone
        return pinned
    }
}

public enum ReminderTrigger: Hashable, Codable, Sendable {
    /// A to-do with no alert.
    case none
    case time(TimeTrigger)
    case location(LocationTrigger)

    /// The parts that decide when each occurrence is. Pre-alarms, nags and DayMinder only add alerts around those
    /// times, so a change to them alone leaves what's done, snoozed or moved where it was.
    public var schedule: ReminderTrigger {
        guard case .time(var time) = self else { return self }
        time.preAlarmMinutes = []
        time.nag = nil
        time.dayMinder = nil
        return .time(time)
    }
}

public struct ReminderSpec: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    /// Plain text; lines written as `- [ ] item` form a checklist (see `NotesChecklist`).
    public var notes: String
    public var categoryID: UUID?
    public var trigger: ReminderTrigger
    public var alertStyle: AlertStyle
    public var soundID: String
    public var snoozeMinutes: Int
    public var isCompleted: Bool
    public var completedAt: Date?
    public var createdAt: Date

    public init(
        id: UUID = UUID(), title: String, notes: String = "", categoryID: UUID? = nil,
        trigger: ReminderTrigger = .none, alertStyle: AlertStyle = .notification,
        soundID: String = SoundID.appDefault, snoozeMinutes: Int = 10,
        isCompleted: Bool = false, completedAt: Date? = nil, createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.categoryID = categoryID
        self.trigger = trigger
        self.alertStyle = alertStyle
        self.soundID = soundID
        self.snoozeMinutes = snoozeMinutes
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.createdAt = createdAt
    }
}

/// What the user did with one occurrence of a reminder, keyed by its original scheduled time so that
/// replanning never loses a snooze. Clear a reminder's states when its schedule is edited.
public struct OccurrenceState: Hashable, Codable, Sendable {
    public var reminderID: UUID
    public var occurrence: LocalDateTime
    public var doneAt: Date?
    public var snoozedUntil: Date?
    public var snoozeCount: Int
    /// Moved earlier or later before it went off. It goes off then instead, with everything that comes with it.
    /// Missing from data saved before moving existed, which reads as not moved.
    public var movedTo: Date?

    public init(
        reminderID: UUID, occurrence: LocalDateTime, doneAt: Date? = nil,
        snoozedUntil: Date? = nil, snoozeCount: Int = 0, movedTo: Date? = nil
    ) {
        self.reminderID = reminderID
        self.occurrence = occurrence
        self.doneAt = doneAt
        self.snoozedUntil = snoozedUntil
        self.snoozeCount = snoozeCount
        self.movedTo = movedTo
    }
}

public struct CategorySpec: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// "#RRGGBB".
    public var colorHex: String
    /// An SF Symbol name.
    public var symbolName: String
    public var sortOrder: Int

    public init(id: UUID = UUID(), name: String, colorHex: String, symbolName: String, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.symbolName = symbolName
        self.sortOrder = sortOrder
    }
}
