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

    /// What the Reminders screen shows. Kept until it's changed back.
    var reminderListShow: ReminderList.Show {
        didSet { defaults.set(reminderListShow.rawValue, forKey: "reminderListShow") }
    }
    /// The category the Reminders screen is filtered to, if any.
    var reminderCategoryFilter: UUID? {
        didSet { defaults.set(reminderCategoryFilter?.uuidString, forKey: "reminderCategoryFilter") }
    }

    /// Whether the Quick reminder field sits at the bottom of the Reminders screen.
    var showsQuickReminder: Bool {
        didSet { defaults.set(showsQuickReminder, forKey: "showsQuickReminder") }
    }

    /// How a reminder marked done in the list leaves it.
    var doneAnimation: DoneAnimation {
        didSet { defaults.set(doneAnimation.rawValue, forKey: "doneAnimation") }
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
            "showsQuickReminder": true,
            "doneAnimation": DoneAnimation.strikeOff.rawValue,
        ])
        defaultSoundID = defaults.string(forKey: "defaultSoundID") ?? SoundID.appDefault
        defaultAlertStyle = AlertStyle(rawValue: defaults.string(forKey: "defaultAlertStyle") ?? "") ?? .notification
        defaultSnoozeMinutes = defaults.integer(forKey: "defaultSnoozeMinutes")
        morningHour = defaults.integer(forKey: "morningHour")
        eveningHour = defaults.integer(forKey: "eveningHour")
        autoBackupEnabled = defaults.bool(forKey: "autoBackupEnabled")
        lastBackupDate = defaults.object(forKey: "lastBackupDate") as? Date
        // Backups used to be copied to a folder the user chose as well. That's gone, so its bookmark goes too.
        defaults.removeObject(forKey: "backupFolderBookmark")
        reminderListShow = ReminderList.Show(rawValue: defaults.string(forKey: "reminderListShow") ?? "") ?? .all
        reminderCategoryFilter = defaults.string(forKey: "reminderCategoryFilter").flatMap(UUID.init(uuidString:))
        showsQuickReminder = defaults.bool(forKey: "showsQuickReminder")
        doneAnimation = DoneAnimation(rawValue: defaults.string(forKey: "doneAnimation") ?? "") ?? .strikeOff
        quickTimers = defaults.data(forKey: "quickTimers")
            .flatMap { try? JSONDecoder().decode([QuickTimerPreset].self, from: $0) } ?? QuickTimerPreset.defaults
    }

    /// Everything in Settings back as it was when Evoke was installed, along with the Reminders filter and the quick
    /// timers. Reminders, timers and backups aren't settings, so they stay, as does what the scheduler keeps track of.
    func resetToDefaults() {
        for key in ["defaultSoundID", "defaultAlertStyle", "defaultSnoozeMinutes", "morningHour", "eveningHour",
                    "autoBackupEnabled", "showsQuickReminder", "doneAnimation", "reminderListShow", "reminderCategoryFilter",
                    "quickTimers"] {
            defaults.removeObject(forKey: key)
        }
        // With the stored values gone, the registered defaults show through again.
        defaultSoundID = defaults.string(forKey: "defaultSoundID") ?? SoundID.appDefault
        defaultAlertStyle = AlertStyle(rawValue: defaults.string(forKey: "defaultAlertStyle") ?? "") ?? .notification
        defaultSnoozeMinutes = defaults.integer(forKey: "defaultSnoozeMinutes")
        morningHour = defaults.integer(forKey: "morningHour")
        eveningHour = defaults.integer(forKey: "eveningHour")
        autoBackupEnabled = defaults.bool(forKey: "autoBackupEnabled")
        showsQuickReminder = defaults.bool(forKey: "showsQuickReminder")
        doneAnimation = .strikeOff
        reminderListShow = .all
        reminderCategoryFilter = nil
        quickTimers = QuickTimerPreset.defaults
    }

    func newReminder(title: String = "", start: LocalDateTime? = nil) -> ReminderSpec {
        ReminderSpec(
            title: title, trigger: start.map { .time(TimeTrigger(start: $0)) } ?? .none,
            alertStyle: defaultAlertStyle, soundID: defaultSoundID, snoozeMinutes: defaultSnoozeMinutes)
    }
}
