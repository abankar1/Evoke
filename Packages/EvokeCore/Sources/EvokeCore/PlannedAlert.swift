import CryptoKit
import Foundation

/// A schedule the system can repeat on its own, so one request covers every future occurrence.
/// Notifications accept all three; AlarmKit only repeats weekly.
public enum RepeatPattern: Hashable, Sendable {
    /// All seven days means daily.
    case weekly(WeekdaySet, hour: Int, minute: Int)
    /// `day` is at most 28, so every month has it.
    case monthly(day: Int, hour: Int, minute: Int)
    case yearly(month: Int, day: Int, hour: Int, minute: Int)

    /// Calendar components that together describe the pattern. A repeating notification needs one request per
    /// entry (see `PlannedAlert.notificationRequestIDs`).
    public var matchComponents: [DateComponents] {
        switch self {
        case .weekly(let days, let hour, let minute):
            if days == .everyDay { return [DateComponents(hour: hour, minute: minute, second: 0)] }
            return days.days.map { DateComponents(hour: hour, minute: minute, second: 0, weekday: $0.rawValue) }
        case .monthly(let day, let hour, let minute):
            return [DateComponents(day: day, hour: hour, minute: minute, second: 0)]
        case .yearly(let month, let day, let hour, let minute):
            return [DateComponents(month: month, day: day, hour: hour, minute: minute, second: 0)]
        }
    }

    /// The pattern's first match after `date`.
    public func nextDate(after date: Date, calendar: Calendar) -> Date? {
        matchComponents.compactMap {
            calendar.nextDate(
                after: date, matching: $0, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
        }.min()
    }

    var signature: String {
        switch self {
        case .weekly(let days, let hour, let minute):
            "weekly:\(days.days.map { String($0.rawValue) }.joined(separator: ",")):\(hour):\(minute)"
        case .monthly(let day, let hour, let minute):
            "monthly:\(day):\(hour):\(minute)"
        case .yearly(let month, let day, let hour, let minute):
            "yearly:\(month)-\(day):\(hour):\(minute)"
        }
    }
}

/// One alert the app should hand to the system, as decided by `AlertPlanner`.
public struct PlannedAlert: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case main, preAlarm, nag, dayMinder, snooze, timerEnd, queueStep, countUpTarget
        /// "Open the app": marks where the plan ran out of room.
        case sentinel
    }

    public enum Delivery: String, Hashable, Codable, Sendable {
        case notification, alarm
    }

    public enum Trigger: Hashable, Sendable {
        case once(Date)
        case repeating(RepeatPattern)
        case location(LocationTrigger)
    }

    public enum Owner: Hashable, Sendable {
        case reminder(UUID)
        case timer(UUID)
        case app
    }

    /// Derived from `key` and the alert's content, so an unchanged alert keeps its id across plans and any
    /// change produces a new one. AlarmKit exposes nothing but ids, so this is how edits are detected.
    public private(set) var id: UUID
    /// Human-readable identity: owner, occurrence, kind and index.
    public var key: String
    public var owner: Owner
    /// The occurrence this alert belongs to; nil for repeating and location alerts.
    public var occurrence: LocalDateTime?
    public var kind: Kind
    public var index: Int
    public var delivery: Delivery
    public var trigger: Trigger
    /// Nil only for location alerts.
    public var nextFireDate: Date?
    public var title: String
    public var body: String
    public var soundID: String
    public var snoozeMinutes: Int
    /// The reminder nags or uses DayMinders, so an alarm's second button should be Done rather than Snooze.
    public var isNagging: Bool

    init(
        key: String, owner: Owner, occurrence: LocalDateTime?, kind: Kind, index: Int, delivery: Delivery,
        trigger: Trigger, nextFireDate: Date?, title: String, body: String, soundID: String,
        snoozeMinutes: Int, isNagging: Bool
    ) {
        id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        self.key = key
        self.owner = owner
        self.occurrence = occurrence
        self.kind = kind
        self.index = index
        self.delivery = delivery
        self.trigger = trigger
        self.nextFireDate = nextFireDate
        self.title = title
        self.body = body
        self.soundID = soundID
        self.snoozeMinutes = snoozeMinutes
        self.isNagging = isNagging
        assignStableID()
    }

    /// Identifiers for the notification requests this alert needs; a weekly pattern on some days needs one per day.
    public var notificationRequestIDs: [String] {
        guard case .repeating(let pattern) = trigger else { return [id.uuidString] }
        let count = pattern.matchComponents.count
        return count == 1 ? [id.uuidString] : (0..<count).map { "\(id.uuidString).\($0)" }
    }

    mutating func assignStableID() {
        id = StableID.uuid(key + "|" + signature)
    }

    private var signature: String {
        let when = switch trigger {
        case .once(let date):
            "once:\(Int(date.timeIntervalSince1970.rounded()))"
        case .repeating(let pattern):
            "repeat:\(pattern.signature)"
        case .location(let place):
            "location:\(place.latitude),\(place.longitude),\(place.radius),\(place.onArrive),\(place.onLeave),\(place.repeats)"
        }
        return [delivery.rawValue, when, title, body, soundID, String(snoozeMinutes), String(isNagging)]
            .joined(separator: "|")
    }
}

/// Name-based (version 5) UUIDs.
public enum StableID {
    private static let namespace = withUnsafeBytes(
        of: UUID(uuidString: "6F0C3A52-4B8E-4C7D-9A1E-2D5B7C9E0F13")!.uuid
    ) { Data($0) }

    public static func uuid(_ name: String) -> UUID {
        var hash = Insecure.SHA1()
        hash.update(data: namespace)
        hash.update(data: Data(name.utf8))
        var b = Array(hash.finalize())
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (
            b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
