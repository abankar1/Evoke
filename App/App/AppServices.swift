import Foundation
import SwiftData
import UserNotifications

/// The app's long-lived objects. Shared because intents and notification buttons can start the app with no window,
/// and they need the same store the screens use.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let container: ModelContainer
    let store: ReminderStore
    let settings: AppSettings
    let coordinator: AlertCoordinator
    let timers: TimerController
    let backups: BackupService

    private let notificationResponder: NotificationResponder
    private let shortcutNames = ShortcutNamesUpdater()
    private let isUITesting: Bool

    private init() {
        let isUITesting = CommandLine.arguments.contains("-uiTesting")
        self.isUITesting = isUITesting
        do {
            container = try AppDatabase.makeContainer(inMemory: isUITesting)
        } catch {
            // Carrying on without it would quietly lose everything the user enters.
            fatalError("Couldn't open the reminders database: \(error)")
        }
        store = ReminderStore(context: container.mainContext)
        // UI tests get settings of their own, fresh each run, so they can't see or leave behind anyone else's.
        settings = isUITesting ? AppSettings(defaults: Self.freshDefaults(named: "uiTesting")) : AppSettings()
        coordinator = AlertCoordinator(store: store, settings: settings, asksForPermission: !isUITesting)
        timers = TimerController(context: container.mainContext, asksForPermission: !isUITesting)
        backups = BackupService(store: store, timers: timers, settings: settings)
        ReminderListModel.prime(from: store, settings: settings)
        let coordinator = coordinator
        let timers = timers
        // Siri's phrases with a timer or reminder in them only know the names it was last told.
        let shortcutNames = shortcutNames
        timers.onChange = {
            coordinator.requestReplan()
            shortcutNames.namesMayHaveChanged()
        }
        coordinator.storeChanged = { shortcutNames.namesMayHaveChanged() }
        timers.settle = { await coordinator.settle() }
        coordinator.timerEntries = { timers.notificationEntries() }
        coordinator.syncTimers = { timers.sync() }
        coordinator.restartTimer = { await timers.start(id: $0) }

        // Here rather than in a view: iOS needs the delegate in place before launch finishes.
        notificationResponder = NotificationResponder(coordinator: coordinator)
        UNUserNotificationCenter.current().delegate = notificationResponder
        timers.activate()
        coordinator.start()
        shortcutNames.updateNow()
        backUpIfDue()
    }

    /// Called whenever the app comes back as well as at launch, because iOS can keep it suspended for days without
    /// ever starting it afresh.
    func backUpIfDue() {
        if !isUITesting { backups.backUpIfDue() }
    }

    private static func freshDefaults(named name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
