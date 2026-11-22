import CoreLocation
import Foundation
import ReminderCore
import UserNotifications

/// Which reminder a delivered alert is about. Notifications carry it in `userInfo`, so it has to survive as
/// property-list values.
struct AlertReference: Hashable, Sendable, Identifiable {
    private static let reminderKey = "reminderID"
    private static let occurrenceKey = "occurrence"

    var reminderID: UUID
    /// Nil for repeating alerts, which fire without knowing which occurrence they're for.
    var occurrence: LocalDateTime?

    var id: UUID { reminderID }

    init(reminderID: UUID, occurrence: LocalDateTime?) {
        self.reminderID = reminderID
        self.occurrence = occurrence
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let text = userInfo[Self.reminderKey] as? String, let id = UUID(uuidString: text) else { return nil }
        reminderID = id
        occurrence = (userInfo[Self.occurrenceKey] as? [Int]).flatMap(Self.occurrence(from:))
    }

    /// The same thing as a single string, for an intent's parameter.
    var token: String {
        guard let occurrence else { return reminderID.uuidString }
        return ([reminderID.uuidString] + Self.numbers(for: occurrence).map(String.init)).joined(separator: ",")
    }

    init?(token: String) {
        let parts = token.split(separator: ",").map(String.init)
        guard let first = parts.first, let id = UUID(uuidString: first) else { return nil }
        reminderID = id
        occurrence = Self.occurrence(from: parts.dropFirst().compactMap(Int.init))
    }

    var userInfo: [String: Any] {
        var info: [String: Any] = [Self.reminderKey: reminderID.uuidString]
        if let occurrence {
            info[Self.occurrenceKey] = Self.numbers(for: occurrence)
        }
        return info
    }

    /// Year, month, day, hour and minute, then a 1 for the second time through an hour the clocks repeat. Without
    /// it, Done on the second 1:00's alert would finish the first 1:00 instead. The 1 is only added when it's needed,
    /// so every other occurrence is written as it always was.
    private static func numbers(for occurrence: LocalDateTime) -> [Int] {
        let parts = [occurrence.year, occurrence.month, occurrence.day, occurrence.hour, occurrence.minute]
        return occurrence.isSecondInstance ? parts + [1] : parts
    }

    /// Reads both forms, since notifications and alarms set before the flag was carried have only five numbers.
    private static func occurrence(from numbers: [Int]) -> LocalDateTime? {
        guard numbers.count == 5 || numbers.count == 6 else { return nil }
        return LocalDateTime(
            year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4],
            isSecondInstance: numbers.count == 6 && numbers[5] == 1)
    }
}

/// Turns the planner's alerts into notification requests.
enum NotificationBuilder {
    static let reminderCategory = "REMINDER"
    /// The same buttons, with the notification extension showing the checklist above them.
    static let checklistCategory = "REMINDER_CHECKLIST"
    /// Done only: a place has no time to snooze to, and a pre-alarm's snooze would leave its main alert where it was.
    static let placeCategory = "REMINDER_PLACE"
    static let placeChecklistCategory = "REMINDER_PLACE_CHECKLIST"
    static let timerCategory = "TIMER"
    static let restartTimerAction = "RESTART_TIMER"
    private static let timerKey = "timerID"
    /// Read by the notification extension.
    private static let notesKey = "notes"

    static func timerID(in userInfo: [AnyHashable: Any]) -> UUID? {
        (userInfo[timerKey] as? String).flatMap(UUID.init(uuidString:))
    }

    enum Action: String, CaseIterable {
        case done = "DONE"
        case snooze5 = "SNOOZE_5"
        case snooze15 = "SNOOZE_15"
        case snooze60 = "SNOOZE_60"
        case snoozeDay = "SNOOZE_DAY"

        var snoozeMinutes: Int? {
            switch self {
            case .snooze5: 5
            case .snooze15: 15
            case .snooze60: 60
            case .snoozeDay: 1_440
            case .done: nil
            }
        }
    }

    static func categories() -> Set<UNNotificationCategory> {
        func snooze(_ action: Action, title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: action.rawValue, title: title, options: [], icon: UNNotificationActionIcon(systemImageName: "zzz"))
        }
        let done = UNNotificationAction(
            identifier: Action.done.rawValue, title: "Done", options: [],
            icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let actions = [
            done,
            snooze(.snooze5, title: "Snooze 5 min"),
            snooze(.snooze15, title: "Snooze 15 min"),
            snooze(.snooze60, title: "Snooze 1 hour"),
            snooze(.snoozeDay, title: "Snooze 1 day"),
        ]
        let restart = UNNotificationAction(
            identifier: restartTimerAction, title: "Restart", options: [],
            icon: UNNotificationActionIcon(systemImageName: "arrow.counterclockwise"))
        // The custom dismiss action means swiping one away also reaches the app, which uses it to replan.
        return [
            UNNotificationCategory(identifier: reminderCategory, actions: actions, intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(identifier: checklistCategory, actions: actions, intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(identifier: placeCategory, actions: [done], intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(identifier: placeChecklistCategory, actions: [done], intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(identifier: timerCategory, actions: [restart], intentIdentifiers: [], options: .customDismissAction),
        ]
    }

    /// `notes` gives a reminder's notes, for the ones with a checklist to show.
    static func requests(
        for alert: PlannedAlert, calendar: Calendar, notes: (UUID) -> String? = { _ in nil }
    ) -> [UNNotificationRequest] {
        let content = content(for: alert, notes: notes)
        // All of these are carried in the notification, so changing any of them has to replace the request.
        var carried = [content.categoryIdentifier, content.userInfo[notesKey] as? String ?? "", SoundCatalog.shared.sound(id: alert.soundID)?.file ?? ""]
        // A repeating trigger keeps the time zone it was made in. iOS doesn't always tell the app when the zone
        // changes, such as when it wasn't running, so the zone goes in the identifier and a new one replaces it.
        if case .repeating = alert.trigger {
            carried.append(calendar.timeZone.identifier)
        }
        let version = ".\(StableID.uuid(carried.joined(separator: "\n")).uuidString.prefix(8))"
        switch alert.trigger {
        case .once(let date):
            let parts: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second, .calendar, .timeZone]
            let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents(parts, from: date), repeats: false)
            return [UNNotificationRequest(identifier: alert.id.uuidString + version, content: content, trigger: trigger)]
        case .repeating(let pattern):
            return zip(alert.notificationRequestIDs, pattern.matchComponents).map { identifier, components in
                // Without the calendar, a phone set to the Buddhist or Hebrew calendar would read these months differently.
                var components = components
                components.calendar = calendar
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                return UNNotificationRequest(identifier: identifier + version, content: content, trigger: trigger)
            }
        case .location(let place):
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), radius: place.radius,
                identifier: alert.id.uuidString)
            region.notifyOnEntry = place.onArrive
            region.notifyOnExit = place.onLeave
            let trigger = UNLocationNotificationTrigger(region: region, repeats: place.repeats)
            return [UNNotificationRequest(identifier: alert.id.uuidString + version, content: content, trigger: trigger)]
        }
    }

    private static func content(for alert: PlannedAlert, notes: (UUID) -> String?) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = sound(id: alert.soundID)
        switch alert.owner {
        case .reminder(let id):
            var isDoneOnly = alert.kind == .preAlarm
            if case .location = alert.trigger { isDoneOnly = true }
            content.categoryIdentifier = isDoneOnly ? placeCategory : reminderCategory
            // Keeps a run of nags in one stack.
            content.threadIdentifier = id.uuidString
            var info = AlertReference(reminderID: id, occurrence: alert.occurrence).userInfo
            if let text = notes(id), !NotesChecklist.items(text).isEmpty {
                content.categoryIdentifier = isDoneOnly ? placeChecklistCategory : checklistCategory
                info[notesKey] = text
            }
            content.userInfo = info
        case .timer(let id):
            content.categoryIdentifier = timerCategory
            content.threadIdentifier = id.uuidString
            content.userInfo = [timerKey: id.uuidString]
        case .app:
            break
        }
        return content
    }

    private static func sound(id: String) -> UNNotificationSound {
        guard let sound = SoundCatalog.shared.sound(id: id) else { return .default }
        return UNNotificationSound(named: UNNotificationSoundName(sound.file))
    }
}

/// The parts of the notification center the app uses, so scheduling can be tested without the system's. On the main
/// actor because requests aren't Sendable.
@MainActor
protocol NotificationCenterClient {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async
    func setCategories(_ categories: Set<UNNotificationCategory>)
    func pendingIdentifiers() async -> Set<String>
    func add(_ request: UNNotificationRequest) async throws
    func removePending(_ identifiers: [String])
    func removeDelivered(reminderID: UUID) async
}

struct SystemNotificationCenter: NotificationCenterClient {
    private var center: UNUserNotificationCenter { .current() }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func setCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }

    func pendingIdentifiers() async -> Set<String> {
        Set(await center.pendingNotificationRequests().map(\.identifier))
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            center.add(request) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func removePending(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(reminderID: UUID) async {
        let delivered = await center.deliveredNotifications().filter {
            AlertReference(userInfo: $0.request.content.userInfo)?.reminderID == reminderID
        }
        center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request.identifier))
    }
}
