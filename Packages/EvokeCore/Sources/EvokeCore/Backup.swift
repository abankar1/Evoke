import Foundation

/// A versioned JSON snapshot of the user's data. Backups hold everything; shared files hold a single item.
public struct BackupEnvelope: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case backup, share
    }

    public static let formatIdentifier = "com.akshaybankar.evoke"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var kind: Kind
    public var exportedAt: Date
    public var appVersion: String?
    public var categories: [CategorySpec]
    public var reminders: [ReminderSpec]
    public var timers: [TimerSpec]
    public var occurrenceStates: [OccurrenceState]

    public init(
        kind: Kind = .backup, exportedAt: Date, appVersion: String? = nil, categories: [CategorySpec] = [],
        reminders: [ReminderSpec] = [], timers: [TimerSpec] = [], occurrenceStates: [OccurrenceState] = []
    ) {
        format = Self.formatIdentifier
        version = Self.currentVersion
        self.kind = kind
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.categories = categories
        self.reminders = reminders
        self.timers = timers
        self.occurrenceStates = occurrenceStates
    }
}

public enum BackupCodec {
    public enum Failure: Error, Equatable {
        case notABackup
        /// Made by a newer version of the app.
        case unsupportedVersion(Int)
    }

    public static let backupExtension = "evokebackup"
    public static let shareExtension = "evoke"

    /// Dates are stored to the second.
    public static func encode(_ envelope: BackupEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> BackupEnvelope {
        struct Header: Decodable {
            var format: String?
            var version: Int?
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == BackupEnvelope.formatIdentifier,
              let version = header.version
        else { throw Failure.notABackup }
        guard version <= BackupEnvelope.currentVersion else { throw Failure.unsupportedVersion(version) }
        return try decoder.decode(BackupEnvelope.self, from: data).sanitized()
    }

    /// `copy` tells apart backups made in the same minute: the second one ends "0905 2", the third "0905 3".
    public static func suggestedFileName(for date: Date, calendar: Calendar, copy: Int = 1) -> String {
        let time = LocalDateTime(date, calendar: calendar)
        let stamp = String(
            format: "%04d-%02d-%02d %02d%02d", time.year, time.month, time.day, time.hour, time.minute)
        let suffix = copy > 1 ? " \(copy)" : ""
        return "Evoke Backup \(stamp)\(suffix).\(backupExtension)"
    }

    /// Whether the backup named `name` was made after the one named `other`. The names start with the time, and
    /// numbers are compared as numbers, so "0905 10" comes after "0905 9", which comes after plain "0905".
    public static func isNewer(_ name: String, than other: String) -> Bool {
        let a = (name as NSString).deletingPathExtension
        let b = (other as NSString).deletingPathExtension
        return a.compare(b, options: .numeric) == .orderedDescending
    }
}

// MARK: Checking what comes in

/// Ranges for the numbers in a file. Each is at least as wide as anything the app lets people pick, so the app's own
/// backups come through unchanged.
private enum Limits {
    /// The repeat editor's own range.
    static let repeatInterval = 1...999
    static let years = 1900...2200
    /// Pre-alarms imported from Apple's Reminders app can be further ahead than the editor offers.
    static let preAlarmMinutes = 0...(366 * 1_440)
    static let snoozeMinutes = 1...1_440
    static let nagMinutes = 1...(7 * 1_440)
    static let dayMinderMinutes = 0...1_440
    static let snoozeCount = 0...10_000
    static let sortOrder = -1_000_000...1_000_000
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

extension BackupEnvelope {
    /// A file can come from anyone, by AirDrop, Mail or Files, and decoding only checks the shape. A huge repeat
    /// interval or duration would overflow the schedule maths and crash the app every time it opened, so every
    /// number is pulled back into a range the app could have saved itself.
    func sanitized() -> BackupEnvelope {
        var envelope = self
        envelope.categories = categories.map {
            var category = $0
            category.sortOrder = category.sortOrder.clamped(to: Limits.sortOrder)
            return category
        }
        envelope.reminders = reminders.map { $0.sanitized() }
        envelope.timers = timers.map { $0.sanitized() }
        envelope.occurrenceStates = occurrenceStates.map {
            var state = $0
            state.occurrence = state.occurrence.sanitized()
            state.snoozeCount = state.snoozeCount.clamped(to: Limits.snoozeCount)
            return state
        }
        return envelope
    }
}

extension ReminderSpec {
    fileprivate func sanitized() -> ReminderSpec {
        var spec = self
        spec.snoozeMinutes = snoozeMinutes.clamped(to: Limits.snoozeMinutes)
        switch trigger {
        case .none:
            break
        case .time(let time):
            spec.trigger = .time(time.sanitized())
        case .location(var place):
            place.latitude = place.latitude.clamped(to: -90...90)
            place.longitude = place.longitude.clamped(to: -180...180)
            spec.trigger = .location(place)
        }
        return spec
    }
}

extension TimeTrigger {
    fileprivate func sanitized() -> TimeTrigger {
        var trigger = self
        trigger.start = start.sanitized()
        trigger.recurrence = recurrence?.sanitized()
        trigger.preAlarmMinutes = preAlarmMinutes.map { $0.clamped(to: Limits.preAlarmMinutes) }
        trigger.nag = nag.map {
            Nag(
                intervalMinutes: $0.intervalMinutes.clamped(to: Limits.nagMinutes),
                maxDurationMinutes: $0.maxDurationMinutes.clamped(to: Limits.nagMinutes))
        }
        trigger.dayMinder = dayMinder.map {
            DayMinder(
                everyMinutes: $0.everyMinutes.clamped(to: Limits.dayMinderMinutes),
                durationMinutes: $0.durationMinutes.clamped(to: Limits.dayMinderMinutes))
        }
        return trigger
    }
}

extension RecurrenceRule {
    fileprivate func sanitized() -> RecurrenceRule {
        let every = { (interval: Int) in interval.clamped(to: Limits.repeatInterval) }
        let frequency: Frequency = switch frequency {
        case .minutes(let interval): .minutes(interval: every(interval))
        case .hours(let interval): .hours(interval: every(interval))
        case .days(let interval): .days(interval: every(interval))
        case .weeks(let interval, let on): .weeks(interval: every(interval), on: on)
        case .months(let interval, let pattern): .months(interval: every(interval), on: pattern.sanitized())
        case .years(let interval): .years(interval: every(interval))
        }
        let end: End = switch end {
        case .onDate(let day): .onDate(day.sanitized())
        case .afterOccurrences(let count): .afterOccurrences(max(0, count))
        case .never: .never
        }
        return RecurrenceRule(frequency, end: end)
    }
}

extension RecurrenceRule.MonthlyPattern {
    fileprivate func sanitized() -> Self {
        switch self {
        case .day(let day): .day(day.clamped(to: 1...31))
        case .weekday(let weekday, let ordinal): // Counting back from the end, -1 (last) to -5, is as valid as counting forward.
            .weekday(weekday, ordinal: ordinal < 0 ? ordinal.clamped(to: -5...(-1)) : ordinal.clamped(to: 1...5))
        case .lastDay: .lastDay
        }
    }
}

extension LocalDate {
    fileprivate func sanitized() -> LocalDate {
        let year = year.clamped(to: Limits.years)
        let month = month.clamped(to: 1...12)
        return LocalDate(year: year, month: month, day: day.clamped(to: 1...LocalDate.daysInMonth(year: year, month: month)))
    }
}

extension LocalDateTime {
    fileprivate func sanitized() -> LocalDateTime {
        LocalDateTime(localDate.sanitized(), hour: hour.clamped(to: 0...23), minute: minute.clamped(to: 0...59))
    }
}

extension TimerSpec {
    fileprivate func sanitized() -> TimerSpec {
        var spec = self
        spec.kind = switch kind {
        case .countdown(let duration): .countdown(duration: TimerMath.clampedDuration(duration))
        case .countUp(let target): .countUp(target: target.map(TimerMath.clampedDuration))
        case .queue(let steps): .queue(steps: steps.map {
            var step = $0
            step.duration = TimerMath.clampedDuration(step.duration)
            return step
        })
        }
        return spec
    }
}
