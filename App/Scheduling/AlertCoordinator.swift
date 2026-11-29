import BackgroundTasks
import Foundation
import Observation
import EvokeCore
import UIKit
import UserNotifications
import WidgetKit

/// Keeps what the system has scheduled in step with the reminders. It runs without any UI, because notification
/// actions and background refresh start the app with no window.
@MainActor @Observable
final class AlertCoordinator {
    enum NotificationAccess {
        case unknown, allowed, denied
    }

    static let refreshTaskIdentifier = "com.akshaybankar.Evoke.replan"

    private(set) var notificationAccess = NotificationAccess.unknown
    private(set) var alarmAccess = AlarmAccess.notDetermined
    private(set) var locationAccess = LocationAccess.notDetermined
    private(set) var lastPlan: PlanResult?
    /// Alarms iOS refused at the last replan, which went out as notifications instead.
    private(set) var refusedAlarmCount = 0
    /// Why iOS turned down a notification at the last replan, if it did.
    private(set) var lastNotificationProblem: String?
    /// The alert shown as a pop-up inside the app.
    var popup: AlertReference? {
        didSet {
            // It stays in the window it opened in, even if the user moves to another while it's up.
            if popup == nil {
                popupWindow = nil
            } else if oldValue == nil {
                popupWindow = bestWindow
            }
        }
    }
    /// Where the pop-up shows. An iPad can have several Evoke windows, and the pop-up should be in just one of them.
    /// Nil only before any window has come to the front, and then the first one that does takes it.
    private(set) var popupWindow: UUID?
    /// Every open window, the one that came to the front most recently first.
    @ObservationIgnored private var windows: [UUID] = []
    /// The open windows that aren't in the background.
    @ObservationIgnored private var foregroundWindows: Set<UUID> = []

    /// Running timers that alert through notifications, for the plan.
    @ObservationIgnored var timerEntries: () -> [TimerEntry] = { [] }
    /// Tells the timers to catch up, because a delivered alert means one may have finished.
    @ObservationIgnored var syncTimers: () -> Void = {}
    @ObservationIgnored var restartTimer: (UUID) async -> Void = { _ in }
    /// Told whenever the reminders change, as well as the replan they start.
    @ObservationIgnored var storeChanged: () -> Void = {}

    @ObservationIgnored private let store: ReminderStore
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let center: NotificationCenterClient
    @ObservationIgnored private let alarms: AlarmClient
    @ObservationIgnored private let location: LocationClient
    @ObservationIgnored private let asksForPermission: Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let isSheetShowing: @MainActor () -> Bool
    @ObservationIgnored private let isAppActive: @MainActor () -> Bool
    @ObservationIgnored private let publishUpNext: @MainActor (UpNextSnapshot) -> Void
    @ObservationIgnored private let takeChecklistTicks: () -> [ChecklistTick]

    @ObservationIgnored private var lastUpNext: UpNextSnapshot?
    @ObservationIgnored private var seenLocationAccess: LocationAccess?
    @ObservationIgnored private var replanTask: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var needsRebuild = false
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    /// Ringing alarms that have had their pop-up, and the reminders they're for.
    @ObservationIgnored private var ringingShown: [UUID: UUID] = [:]

    init(
        store: ReminderStore, settings: AppSettings, center: NotificationCenterClient = SystemNotificationCenter(),
        alarms: AlarmClient = AlarmSupport.systemClient(), location: LocationClient = SystemLocationClient(),
        asksForPermission: Bool = true, now: @escaping () -> Date = { .now },
        isSheetShowing: @escaping @MainActor () -> Bool = AlertCoordinator.isAnySheetShowing,
        isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        publishUpNext: @escaping @MainActor (UpNextSnapshot) -> Void = AlertCoordinator.saveUpNext,
        takeChecklistTicks: @escaping () -> [ChecklistTick] = ChecklistTicks.takeAll
    ) {
        self.store = store
        self.settings = settings
        self.center = center
        self.alarms = alarms
        self.location = location
        self.asksForPermission = asksForPermission
        self.now = now
        self.isSheetShowing = isSheetShowing
        self.isAppActive = isAppActive
        self.publishUpNext = publishUpNext
        self.takeChecklistTicks = takeChecklistTicks
    }

    // MARK: Windows

    /// A window came to the front. A pop-up with nowhere on screen to show, because it opened before any window was
    /// up or its window has gone to the background, comes here.
    func windowBecameActive(_ window: UUID) {
        windows.removeAll { $0 == window }
        windows.insert(window, at: 0)
        foregroundWindows.insert(window)
        guard popup != nil else { return }
        if let owner = popupWindow, foregroundWindows.contains(owner) { return }
        popupWindow = window
    }

    /// A window went to the background. Its pop-up moves to another window still on screen, if there is one. If not,
    /// as on iPhone, it stays put and is still there when the window comes back.
    func windowWentToBackground(_ window: UUID) {
        foregroundWindows.remove(window)
        if popupWindow == window, let other = frontWindow { popupWindow = other }
    }

    /// A closed window can't show anything, so its pop-up moves to the window most recently in front.
    func windowClosed(_ window: UUID) {
        windows.removeAll { $0 == window }
        foregroundWindows.remove(window)
        if popupWindow == window { popupWindow = bestWindow }
    }

    /// The window most recently in front that's still on screen.
    private var frontWindow: UUID? {
        windows.first { foregroundWindows.contains($0) }
    }

    /// The window on screen most recently in front, or failing that the one most recently in front.
    private var bestWindow: UUID? {
        frontWindow ?? windows.first
    }

    static func saveUpNext(_ snapshot: UpNextSnapshot) {
        snapshot.save()
        WidgetCenter.shared.reloadTimelines(ofKind: "UpNext")
    }

    static func isAnySheetShowing() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    func start() {
        center.setCategories(NotificationBuilder.categories())
        store.onChange = { [weak self] in
            self?.requestReplan()
            self?.storeChanged()
        }
        // Calendar triggers hold on to the time zone they were made in, so a new one needs every request remade.
        for name in [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange] {
            observers.append(Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    self?.requestReplan(rebuild: true)
                }
            })
        }
        observers.append(alarms.watchChanges { [weak self] in self?.requestReplan() })
        location.onChange = { [weak self] in self?.locationAccessChanged() }
        requestReplan()
    }

    // MARK: Replanning

    /// Coalesced: changes that arrive during a replan get one more pass when it ends, not one each.
    func requestReplan(rebuild: Bool = false) {
        needsRebuild = needsRebuild || rebuild
        isStale = true
        guard replanTask == nil else { return }
        replanTask = Task { [weak self] in
            await self?.drainReplans()
        }
    }

    /// Waits for any replan under way, for callers that are about to let the app be suspended.
    func settle() async {
        await replanTask?.value
    }

    private func drainReplans() async {
        while isStale {
            isStale = false
            let rebuild = needsRebuild
            needsRebuild = false
            await replan(rebuild: rebuild)
        }
        replanTask = nil
    }

    /// The reminders and what's happened to them, decoded on a background thread, once for the whole replan.
    private struct Snapshot: Sendable {
        var reminders: [ReminderSpec]
        var states: [OccurrenceState]
    }

    private func snapshot() async -> Snapshot {
        let raw = store.rawSnapshot()
        return await Task.detached(priority: .userInitiated) {
            let decoded = raw.decoded()
            return Snapshot(reminders: decoded.reminders, states: decoded.states)
        }.value
    }

    /// Worked out on a background thread, so a replan after every change never holds up the screen.
    private func makePlan(_ data: Snapshot) async -> PlanResult {
        let input = PlannerInput(
            reminders: data.reminders, occurrenceStates: data.states, timers: timerEntries(), now: now(),
            calendar: store.calendar, alarmsAvailable: alarmAccess == .allowed)
        return await Task.detached(priority: .userInitiated) { AlertPlanner.plan(input) }.value
    }

    private func replan(rebuild: Bool) async {
        applyChecklistTicks()
        var data = await snapshot()
        await refreshAlarmAccess(data.reminders)
        var plan = await makePlan(data)
        // The permission question can stay up for a while, and the alerts it held back may have gone by.
        if await refreshAccess(wantsToAlert: !plan.alerts.isEmpty) {
            data = await snapshot()
            plan = await makePlan(data)
        }
        lastPlan = plan
        refreshLocationAccess(plan)

        let refused = await applyAlarms(plan)
        refusedAlarmCount = refused.count
        let notes = Dictionary(data.reminders.map { ($0.id, $0.notes) }, uniquingKeysWith: { first, _ in first })
        let requests = (plan.alerts.filter { $0.delivery == .notification } + refused)
            .flatMap { NotificationBuilder.requests(for: $0, calendar: store.calendar, notes: { notes[$0] }) }
        let wanted = Set(requests.map(\.identifier))
        let pending = await center.pendingIdentifiers()
        let outdated = rebuild ? pending : pending.subtracting(wanted)
        if !outdated.isEmpty {
            center.removePending(Array(outdated))
        }
        lastNotificationProblem = nil
        for request in requests where rebuild || !pending.contains(request.identifier) {
            do {
                try await center.add(request)
            } catch {
                lastNotificationProblem = error.localizedDescription
            }
        }
        await refreshUpNext(data)
        scheduleBackgroundRefresh()
        showRingingAlarms()
    }

    private func applyChecklistTicks() {
        for tick in takeChecklistTicks() {
            store.setChecklistItem(at: tick.itemIndex, isChecked: tick.isChecked, reminderID: tick.reminderID)
        }
    }

    private nonisolated static let upNextHorizon: TimeInterval = 48 * 3_600
    private nonisolated static let upNextMinimum = 8
    /// Keeps the file small, since the widget reads it on every reload.
    private nonisolated static let upNextLimit = 50

    /// Only when it's changed, because iOS rations how often a widget can reload.
    private func refreshUpNext(_ data: Snapshot) async {
        let moment = now()
        let calendar = store.calendar
        let snapshot = await Task.detached(priority: .userInitiated) {
            Self.upNext(data, now: moment, calendar: calendar)
        }.value
        guard snapshot != lastUpNext else { return }
        lastUpNext = snapshot
        publishUpNext(snapshot)
    }

    private nonisolated static func upNext(_ data: Snapshot, now moment: Date, calendar: Calendar) -> UpNextSnapshot {
        let groups = ReminderList.groups(reminders: data.reminders, states: data.states, now: moment, calendar: calendar)
        let rows = groups.filter { $0.section == .today || $0.section == .upcoming }.flatMap(\.rows)
        // The widget drops each item as it passes and can't ask for more until the app runs again, which may not be
        // for a day or so. So it gets everything in the next two days, and a few beyond that for a quiet spell.
        let horizon = moment.addingTimeInterval(Self.upNextHorizon)
        let items = rows.enumerated().compactMap { index, row -> UpNextSnapshot.Item? in
            guard let date = row.status.nextDate, index < Self.upNextMinimum || date <= horizon else { return nil }
            return UpNextSnapshot.Item(
                id: row.id, title: row.reminder.title.isEmpty ? "Reminder" : row.reminder.title, date: date,
                isAlarm: row.reminder.alertStyle == .alarm)
        }.prefix(Self.upNextLimit)
        let due = groups.first { $0.section == .due }?.rows.count ?? 0
        return UpNextSnapshot(items: Array(items), dueCount: due)
    }

    /// Makes what AlarmKit holds match the plan, and returns the alarms it wouldn't take, so they can go out as
    /// notifications. It only ever touches alarms it set itself: timers and the Lab look after their own, and one
    /// that's ringing or counting down stays until the user deals with it.
    private func applyAlarms(_ plan: PlanResult) async -> [PlannedAlert] {
        let wanted = plan.alerts.filter { $0.delivery == .alarm }
        let wantedIDs = Set(wanted.map(\.id))
        let existing = alarms.alarms()
        for alarm in existing
        where alarm.isWaiting && settings.scheduledAlarmIDs.contains(alarm.id) && !wantedIDs.contains(alarm.id) {
            alarms.cancel(alarm.id)
        }

        let present = Set(existing.map(\.id))
        var refused: [PlannedAlert] = []
        for alert in wanted where !present.contains(alert.id) {
            guard let request = AlarmRequest(alert: alert) else {
                refused.append(alert)
                continue
            }
            do {
                try await alarms.schedule(request)
            } catch {
                refused.append(alert)
            }
        }
        // One that's ringing stays on the books, or a repeating alarm for a deleted reminder could never be removed.
        let mine = settings.scheduledAlarmIDs
        let stillGoing = existing.filter { !$0.isWaiting && mine.contains($0.id) }.map(\.id)
        let kept = wantedIDs.subtracting(refused.map(\.id)).union(stillGoing)
        settings.scheduledAlarmIDs = kept
        var references = settings.alarmReferences
        for alert in wanted {
            if case .reminder(let reminderID) = alert.owner {
                references[alert.id] = AlertReference(reminderID: reminderID, occurrence: alert.occurrence)
            }
        }
        references = references.filter { kept.contains($0.key) }
        if references != settings.alarmReferences { settings.alarmReferences = references }
        return refused
    }

    /// A reminder's alarm going off with the app open gets the pop-up too, as a notification would. iOS puts its own
    /// alarm screen up as well, whatever the app does.
    private func showRingingAlarms() {
        let ringing = Set(alarms.alarms().filter { $0.state == .ringing }.map(\.id))
        for (alarmID, reminderID) in ringingShown where !ringing.contains(alarmID) {
            ringingShown[alarmID] = nil
            // Dealt with on iOS's alarm screen, so the pop-up has nothing left to do.
            if popup?.reminderID == reminderID { popup = nil }
        }
        guard isAppActive() else { return }
        let references = settings.alarmReferences
        for id in ringing where ringingShown[id] == nil {
            guard let reference = references[id] else { continue }
            ringingShown[id] = reference.reminderID
            if popup == nil, !isSheetShowing() { popup = reference }
        }
    }

    /// Silences a reminder's alarm when it's dealt with somewhere other than iOS's alarm screen.
    private func stopRingingAlarms(for reminderID: UUID) {
        let references = settings.alarmReferences
        for alarm in alarms.alarms() where alarm.state == .ringing && references[alarm.id]?.reminderID == reminderID {
            alarms.stop(alarm.id)
        }
    }

    /// Asked when the first alarm-style reminder needs it, like notifications.
    private func refreshAlarmAccess(_ reminders: [ReminderSpec]) async {
        var access = alarms.access
        if access == .notDetermined, asksForPermission, reminders.contains(where: wantsAlarm) {
            access = await alarms.requestAccess()
        }
        alarmAccess = access
    }

    /// iOS only watches regions for an app with location access. The answer comes back through `location.onChange`.
    private func refreshLocationAccess(_ plan: PlanResult) {
        let wantsLocation = plan.alerts.contains {
            if case .location = $0.trigger { return true }
            return false
        }
        if location.access == .notDetermined, wantsLocation, asksForPermission {
            location.requestAccess()
        }
        locationAccess = location.access
        seenLocationAccess = location.access
    }

    /// A place added before the app was allowed location may never be watched, and the first one always is, because
    /// the question only comes up once there's a place to ask about. So access arriving puts every request in again.
    private func locationAccessChanged() {
        let access = location.access
        let wasJustAllowed = access == .allowed && seenLocationAccess != nil && seenLocationAccess != .allowed
        seenLocationAccess = access
        requestReplan(rebuild: wasJustAllowed)
    }

    private func wantsAlarm(_ reminder: ReminderSpec) -> Bool {
        guard reminder.alertStyle == .alarm, !reminder.isCompleted, case .time = reminder.trigger else { return false }
        return true
    }

    /// Asks the first time there's something to alert about, when the question makes sense. True if it asked.
    private func refreshAccess(wantsToAlert: Bool) async -> Bool {
        var status = await center.authorizationStatus()
        let asks = status == .notDetermined && wantsToAlert && asksForPermission
        if asks {
            await center.requestAuthorization()
            status = await center.authorizationStatus()
        }
        switch status {
        case .authorized, .provisional, .ephemeral: notificationAccess = .allowed
        case .denied: notificationAccess = .denied
        default: notificationAccess = .unknown
        }
        return asks
    }

    /// Far-off reminders only fit in iOS's 64 pending slots if the app gets to run now and then to top them up.
    private func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = now().addingTimeInterval(6 * 3_600)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Acting on reminders

    func markDone(_ reminderID: UUID, occurrence: LocalDateTime? = nil) async {
        store.markDone(id: reminderID, occurrence: occurrence, now: now())
        stopRingingAlarms(for: reminderID)
        await center.removeDelivered(reminderID: reminderID)
    }

    /// Done on an alert itself. A place set to alert every time carries on: finishing it for good is what the list
    /// is for. Any other place alerts again on each arrival until it's marked done, so that's what the setting adds.
    func finishAlert(_ reference: AlertReference) async {
        if case .location(let place) = store.reminder(id: reference.reminderID)?.trigger, place.repeats {
            await center.removeDelivered(reminderID: reference.reminderID)
        } else {
            await markDone(reference.reminderID, occurrence: reference.occurrence)
        }
    }

    /// False if there was nothing to snooze, in which case the notification stays too.
    @discardableResult
    func snooze(_ reminderID: UUID, until: Date, occurrence: LocalDateTime? = nil) async -> Bool {
        guard store.snooze(id: reminderID, until: until, occurrence: occurrence, now: now()) else { return false }
        stopRingingAlarms(for: reminderID)
        await center.removeDelivered(reminderID: reminderID)
        return true
    }

    /// Moves a reminder an hour or a day either way: on from now if it has gone off, or from its time if it hasn't.
    @discardableResult
    func shift(_ reminderID: UUID, by shift: ReminderActions.Shift) async -> Bool {
        guard store.shift(id: reminderID, by: shift, now: now()) else { return false }
        // Moved from its pop-up, which stays open: the alarm stopping isn't it being dealt with on iOS's screen.
        ringingShown = ringingShown.filter { $0.value != reminderID }
        stopRingingAlarms(for: reminderID)
        await center.removeDelivered(reminderID: reminderID)
        return true
    }

    /// Moves a reminder to a chosen time, as the pop-up's Done does.
    @discardableResult
    func move(_ reminderID: UUID, to date: Date) async -> Bool {
        guard store.move(id: reminderID, to: date, now: now()) else { return false }
        stopRingingAlarms(for: reminderID)
        await center.removeDelivered(reminderID: reminderID)
        return true
    }

    func moveRange(_ reminderID: UUID) -> ReminderActions.MoveRange? {
        store.moveRange(id: reminderID, now: now())
    }

    /// Whether `shift` would do anything now, for greying out the buttons that wouldn't.
    func canShift(_ reminderID: UUID, by shift: ReminderActions.Shift) -> Bool {
        store.shiftChange(id: reminderID, by: shift, now: now()) != nil
    }

    /// Snooze pressed on a ringing alarm. The ring stops even if it turns out there's nothing to snooze.
    func snoozeAlarm(_ alarmID: UUID, reference: AlertReference, minutes: Int) async {
        alarms.stop(alarmID)
        let until = now().addingTimeInterval(TimeInterval(minutes * 60))
        await snooze(reference.reminderID, until: until, occurrence: reference.occurrence)
        await settle()
    }

    // MARK: Delivered alerts

    /// An alert going off with the app open. It's shown as the pop-up when it can be. A sheet that's already up
    /// would block the pop-up without a word, so then it falls back to a banner.
    func alertArrivedInForeground(_ reference: AlertReference?) -> UNNotificationPresentationOptions {
        syncTimers()
        requestReplan()
        guard let reference else { return [.banner, .sound, .list] }
        if popup?.reminderID == reference.reminderID { return [.sound, .list] }
        if isSheetShowing() { return [.banner, .sound, .list] }
        popup = reference
        return [.sound, .list]
    }

    /// A button pressed on a notification, or the notification tapped or swiped away. The app may have been started
    /// just for this, so nothing is finished until the replan is.
    func handleResponse(actionIdentifier: String, reference: AlertReference?, timerID: UUID? = nil) async {
        syncTimers()
        if actionIdentifier == NotificationBuilder.restartTimerAction, let timerID {
            await restartTimer(timerID)
        }
        if let reference {
            switch actionIdentifier {
            case UNNotificationDefaultActionIdentifier:
                // A sheet the user left open would block the pop-up, which would then sit there unseen and keep any
                // later ones from showing. The pop-up itself is a sheet, but it can be swapped for this one.
                if popup != nil || !isSheetShowing() { popup = reference }
            case UNNotificationDismissActionIdentifier:
                break
            default:
                await perform(NotificationBuilder.Action(rawValue: actionIdentifier), on: reference)
            }
        }
        requestReplan()
        await settle()
    }

    private func perform(_ action: NotificationBuilder.Action?, on reference: AlertReference) async {
        guard let action else { return }
        guard let minutes = action.snoozeMinutes else {
            await finishAlert(reference)
            return
        }
        let date = now().addingTimeInterval(TimeInterval(minutes * 60))
        await snooze(reference.reminderID, until: date, occurrence: reference.occurrence)
    }
}

/// Receives the system's calls, which arrive off the main thread, and passes them on as plain values.
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let coordinator: AlertCoordinator

    init(coordinator: AlertCoordinator) {
        self.coordinator = coordinator
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await coordinator.alertArrivedInForeground(AlertReference(userInfo: notification.request.content.userInfo))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await coordinator.handleResponse(
            actionIdentifier: response.actionIdentifier,
            reference: AlertReference(userInfo: response.notification.request.content.userInfo),
            timerID: NotificationBuilder.timerID(in: response.notification.request.content.userInfo))
    }
}
