import Foundation
import Observation
import ReminderCore

/// Defaults for new reminders, in the App Group so intents and the extensions see the same values.
@MainActor @Observable
final class AppSettings {
    private let defaults: UserDefaults

    var defaultSoundID: String {
        didSet { defaults.set(defaultSoundID, forKey: "defaultSoundID") }
    }
    var defaultAlertStyle: AlertStyle {
        didSet { defaults.set(defaultAlertStyle.rawValue, forKey: "defaultAlertStyle") }
    }
    var defaultSnoozeMinutes: Int {
        didSet { defaults.set(defaultSnoozeMinutes, forKey: "defaultSnoozeMinutes") }
    }
    var morningHour: Int {
        didSet { defaults.set(morningHour, forKey: "morningHour") }
    }
    var eveningHour: Int {
        didSet { defaults.set(eveningHour, forKey: "eveningHour") }
    }

    var autoBackupEnabled: Bool {
        didSet { defaults.set(autoBackupEnabled, forKey: "autoBackupEnabled") }
    }
    var lastBackupDate: Date? {
        didSet { defaults.set(lastBackupDate, forKey: "lastBackupDate") }
    }
    /// A security-scoped bookmark for the folder backups are copied to.
    var backupFolderBookmark: Data? {
        didSet { defaults.set(backupFolderBookmark, forKey: "backupFolderBookmark") }
    }

    /// What the Reminders screen shows. Kept until it's changed back.
    var reminderListShow: ReminderList.Show {
        didSet { defaults.set(reminderListShow.rawValue, forKey: "reminderListShow") }
    }
    /// The category the Reminders screen is filtered to, if any.
    var reminderCategoryFilter: UUID? {
        didSet { defaults.set(reminderCategoryFilter?.uuidString, forKey: "reminderCategoryFilter") }
    }

    /// The buttons under Quick Timer, in order.
    var quickTimers: [QuickTimerPreset] {
        didSet { defaults.set(try? JSONEncoder().encode(quickTimers), forKey: "quickTimers") }
    }

    /// The alarms the scheduler set, so it never touches any it didn't.
    var scheduledAlarmIDs: Set<UUID> {
        get { Set((defaults.stringArray(forKey: "scheduledAlarmIDs") ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString), forKey: "scheduledAlarmIDs") }
    }

    /// What each of those alarms is for. AlarmKit only tells the app which alarm is ringing, and by then it has left
    /// the plan.
    var alarmReferences: [UUID: AlertReference] {
        get {
            let tokens = defaults.dictionary(forKey: "alarmReferences") as? [String: String] ?? [:]
            var references: [UUID: AlertReference] = [:]
            for (id, token) in tokens {
                if let id = UUID(uuidString: id), let reference = AlertReference(token: token) { references[id] = reference }
            }
            return references
        }
        set {
            let tokens = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.uuidString, $0.value.token) })
            defaults.set(tokens, forKey: "alarmReferences")
        }
    }

    init(defaults: UserDefaults = UserDefaults(suiteName: AppGroup.identifier) ?? .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "defaultSoundID": SoundID.appDefault,
            "defaultAlertStyle": AlertStyle.notification.rawValue,
            "defaultSnoozeMinutes": 10,
            "morningHour": 9,
            "eveningHour": 18,
            "autoBackupEnabled": true,
        ])
        defaultSoundID = defaults.string(forKey: "defaultSoundID") ?? SoundID.appDefault
        defaultAlertStyle = AlertStyle(rawValue: defaults.string(forKey: "defaultAlertStyle") ?? "") ?? .notification
        defaultSnoozeMinutes = defaults.integer(forKey: "defaultSnoozeMinutes")
        morningHour = defaults.integer(forKey: "morningHour")
        eveningHour = defaults.integer(forKey: "eveningHour")
        autoBackupEnabled = defaults.bool(forKey: "autoBackupEnabled")
        lastBackupDate = defaults.object(forKey: "lastBackupDate") as? Date
        backupFolderBookmark = defaults.data(forKey: "backupFolderBookmark")
        reminderListShow = ReminderList.Show(rawValue: defaults.string(forKey: "reminderListShow") ?? "") ?? .upcoming
        reminderCategoryFilter = defaults.string(forKey: "reminderCategoryFilter").flatMap(UUID.init(uuidString:))
        quickTimers = defaults.data(forKey: "quickTimers")
            .flatMap { try? JSONDecoder().decode([QuickTimerPreset].self, from: $0) } ?? QuickTimerPreset.defaults
    }

    func newReminder(title: String = "", start: LocalDateTime? = nil) -> ReminderSpec {
        ReminderSpec(
            title: title, trigger: start.map { .time(TimeTrigger(start: $0)) } ?? .none,
            alertStyle: defaultAlertStyle, soundID: defaultSoundID, snoozeMinutes: defaultSnoozeMinutes)
    }
}
