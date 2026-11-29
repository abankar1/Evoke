import AlarmKit
import CoreLocation
import Foundation
import EvokeCore
import SwiftData
import Testing
import UserNotifications
@testable import Evoke

/// Stands in for the system: holds requests the way iOS would.
@MainActor
final class FakeCenter: NotificationCenterClient {
    var status = UNAuthorizationStatus.authorized
    var statusAfterAsking = UNAuthorizationStatus.authorized
    var requests: [String: UNNotificationRequest] = [:]
    var addCount = 0
    var removedDelivered: [UUID] = []
    var askCount = 0
    var categories: Set<UNNotificationCategory> = []
    var onAsk: (() -> Void)?

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization() async {
        askCount += 1
        status = statusAfterAsking
        onAsk?()
    }

    func setCategories(_ categories: Set<UNNotificationCategory>) { self.categories = categories }
    func pendingIdentifiers() async -> Set<String> { Set(requests.keys) }

    func add(_ request: UNNotificationRequest) async throws {
        addCount += 1
        requests[request.identifier] = request
    }

    func removePending(_ identifiers: [String]) {
        for identifier in identifiers { requests[identifier] = nil }
    }

    func removeDelivered(reminderID: UUID) async { removedDelivered.append(reminderID) }

    var titles: [String] { requests.values.map(\.content.title).sorted() }
    var bodies: [String] { requests.values.map(\.content.body) }
}

@MainActor
final class FakeLocation: LocationClient {
    var access = LocationAccess.allowed
    var askCount = 0
    var onChange: (() -> Void)?

    func requestAccess() {
        askCount += 1
    }
}

/// Stands in for AlarmKit, which the Simulator refuses.
@MainActor
final class FakeAlarms: AlarmClient {
    var access = AlarmAccess.allowed
    var accessAfterAsking = AlarmAccess.allowed
    var askCount = 0
    var held: [UUID: ExistingAlarm] = [:]
    var requests: [UUID: AlarmRequest] = [:]
    var refusesEverything = false
    var cancelled: [UUID] = []
    var stopped: [UUID] = []

    func requestAccess() async -> AlarmAccess {
        askCount += 1
        access = accessAfterAsking
        return access
    }

    func alarms() -> [ExistingAlarm] { Array(held.values) }

    func schedule(_ request: AlarmRequest) async throws {
        if refusesEverything {
            // What AlarmKit throws when it's full. Before iOS 26 the coordinator treats any error the same way.
            if #available(iOS 26.0, *) { throw AlarmManager.AlarmError.maximumLimitReached }
            throw NoAlarmClient.Unavailable()
        }
        requests[request.id] = request
        var state = ExistingAlarm.State.waiting
        if case .countdown = request.when { state = .countingDown }
        held[request.id] = ExistingAlarm(id: request.id, state: state)
    }

    func cancel(_ id: UUID) {
        cancelled.append(id)
        held[id] = nil
        requests[id] = nil
    }

    func stop(_ id: UUID) {
        stopped.append(id)
        held[id] = nil
    }

    func pause(_ id: UUID) { held[id]?.state = .paused }
    func resume(_ id: UUID) { held[id]?.state = .countingDown }

    func watchChanges(_ onChange: @escaping @MainActor () -> Void) -> Task<Void, Never> { Task {} }

    var titles: [String] { requests.values.map(\.title).sorted() }
}

extension AlertCoordinator {
    /// One with no way to reach the real system, so a test can't leave anything behind on the device: the same
    /// settings as the app's, with every outside connection replaced.
    @MainActor
    static func forTesting(
        store: ReminderStore, settings: AppSettings, center: NotificationCenterClient, alarms: AlarmClient? = nil,
        location: LocationClient? = nil, now: @escaping () -> Date = { .now },
        isSheetShowing: @escaping @MainActor () -> Bool = { false },
        isAppActive: @escaping @MainActor () -> Bool = { true },
        publishUpNext: @escaping @MainActor (UpNextSnapshot) -> Void = { _ in },
        takeChecklistTicks: @escaping () -> [ChecklistTick] = { [] }
    ) -> AlertCoordinator {
        let deniedAlarms = FakeAlarms()
        deniedAlarms.access = .denied
        return AlertCoordinator(
            store: store, settings: settings, center: center, alarms: alarms ?? deniedAlarms,
            location: location ?? FakeLocation(), now: now, isSheetShowing: isSheetShowing, isAppActive: isAppActive,
            publishUpNext: publishUpNext, takeChecklistTicks: takeChecklistTicks)
    }
}

@MainActor
private final class SheetFlag {
    var isShowing = false
}

@MainActor
private final class AppFlag {
    var isActive = false
}

@MainActor
struct AlertCoordinatorTests {
    let container: ModelContainer
    let store: ReminderStore
    let settings: AppSettings
    let center = FakeCenter()
    let coordinator: AlertCoordinator
    let calendar = Calendar.reminders()
    let now: Date

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        store = ReminderStore(context: container.mainContext)
        settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)")))
        let fixed = LocalDateTime(year: 2030, month: 6, day: 10, hour: 9).date(in: calendar)
        now = fixed
        coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { fixed }, isSheetShowing: { false },
            publishUpNext: { _ in }, takeChecklistTicks: { [] })
    }

    private func start(hoursFromNow hours: Int) -> LocalDateTime {
        LocalDateTime(now.addingTimeInterval(TimeInterval(hours * 3_600)), calendar: calendar)
    }

    private func reminder(_ title: String = "Tea", hoursFromNow hours: Int = 1, rule: RecurrenceRule? = nil, nag: Nag? = nil) -> ReminderSpec {
        ReminderSpec(title: title, trigger: .time(TimeTrigger(start: start(hoursFromNow: hours), recurrence: rule, nag: nag)))
    }

    /// Runs what a real launch does and waits for the system to be up to date.
    private func started() async {
        coordinator.start()
        await coordinator.settle()
    }

    private func save(_ spec: ReminderSpec) async {
        store.save(spec)
        await coordinator.settle()
    }

    @Test func startingRegistersTheActions() async throws {
        await started()
        let reminders = try #require(center.categories.first { $0.identifier == NotificationBuilder.reminderCategory })
        #expect(reminders.actions.map(\.identifier) == NotificationBuilder.Action.allCases.map(\.rawValue))
        #expect(!reminders.actions.contains { $0 is UNTextInputNotificationAction })
        let timers = try #require(center.categories.first { $0.identifier == NotificationBuilder.timerCategory })
        #expect(timers.actions.map(\.identifier) == [NotificationBuilder.restartTimerAction])
    }

    @Test func aPlaceBecomesARegionRequest() async throws {
        await started()
        let place = LocationTrigger(latitude: 51.5, longitude: -0.12, radius: 150, placeName: "Home", onArrive: true, onLeave: true, repeats: true)
        await save(ReminderSpec(title: "Bins", trigger: .location(place)))
        let trigger = try #require(center.requests.values.first?.trigger as? UNLocationNotificationTrigger)
        let region = try #require(trigger.region as? CLCircularRegion)
        #expect(region.center.latitude == 51.5)
        #expect(region.radius == 150)
        #expect(region.notifyOnEntry)
        #expect(region.notifyOnExit)
        #expect(trigger.repeats)
    }

    @Test func aPlaceOffersOnlyDone() async throws {
        await started()
        for identifier in [NotificationBuilder.placeCategory, NotificationBuilder.placeChecklistCategory] {
            let category = try #require(center.categories.first { $0.identifier == identifier })
            #expect(category.actions.map(\.identifier) == [NotificationBuilder.Action.done.rawValue])
        }
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        var spec = ReminderSpec(title: "Bins", trigger: .location(place))
        await save(spec)
        #expect(center.requests.values.first?.content.categoryIdentifier == NotificationBuilder.placeCategory)
        spec.notes = "- [ ] Black\n- [ ] Blue"
        await save(spec)
        #expect(center.requests.count == 1)
        #expect(center.requests.values.first?.content.categoryIdentifier == NotificationBuilder.placeChecklistCategory)
    }

    private func notificationDates() -> [Date] {
        center.requests.values.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.sorted()
    }

    @Test func movingAnUpcomingReminderMovesItsNotificationEitherWay() async throws {
        await started()
        let spec = reminder(hoursFromNow: 2)
        await save(spec)
        #expect(await coordinator.shift(spec.id, by: .hourLater))
        await coordinator.settle()
        #expect(notificationDates() == [now.addingTimeInterval(3 * 3_600)])
        #expect(await coordinator.shift(spec.id, by: .hourEarlier))
        #expect(await coordinator.shift(spec.id, by: .hourEarlier))
        await coordinator.settle()
        #expect(notificationDates() == [now.addingTimeInterval(3_600)])
        #expect(!coordinator.canShift(spec.id, by: .dayEarlier))
    }

    @Test func thePopUpsPickedTimeIsSavedOnlyWhenItIsAllowed() async throws {
        await started()
        let spec = reminder(hoursFromNow: 2)
        await save(spec)
        #expect(coordinator.moveRange(spec.id)?.current == now.addingTimeInterval(7_200))
        #expect(await coordinator.move(spec.id, to: now.addingTimeInterval(5_400)))
        await coordinator.settle()
        #expect(notificationDates() == [now.addingTimeInterval(5_400)])
        #expect(!(await coordinator.move(spec.id, to: now.addingTimeInterval(-60))))
    }

    @Test func movingADueReminderSnoozesItFromNow() async throws {
        await started()
        let spec = reminder(hoursFromNow: -1)
        await save(spec)
        #expect(!coordinator.canShift(spec.id, by: .hourEarlier))
        #expect(await coordinator.shift(spec.id, by: .dayLater))
        #expect(store.occurrenceStates().first?.snoozedUntil == calendar.date(byAdding: .day, value: 1, to: now))
        #expect(await coordinator.shift(spec.id, by: .hourEarlier))
        #expect(store.occurrenceStates().first?.snoozedUntil == calendar.date(byAdding: .day, value: 1, to: now)?.addingTimeInterval(-3_600))
    }

    @Test func notificationsOfferADayAsWell() throws {
        let category = try #require(NotificationBuilder.categories().first { $0.identifier == NotificationBuilder.reminderCategory })
        #expect(category.actions.map(\.title).contains("Snooze 1 day"))
    }

    @Test func snoozingAPlaceLeavesItsNotificationAlone() async {
        await started()
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let spec = ReminderSpec(title: "Bins", trigger: .location(place))
        await save(spec)
        #expect(await coordinator.snooze(spec.id, until: now.addingTimeInterval(600)) == false)
        #expect(center.removedDelivered.isEmpty)
    }

    @Test func aLongNagTopsItselfUpWhenTheAppRuns() async throws {
        var clock = now
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { clock }, isSheetShowing: { false },
            publishUpNext: { _ in }, takeChecklistTicks: { [] })
        coordinator.start()
        await coordinator.settle()
        store.save(reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 120)))
        await coordinator.settle()
        #expect(center.requests.values.contains { $0.content.body.hasPrefix("Nag 1 of 120") })

        clock = now.addingTimeInterval(5_400)
        coordinator.requestReplan()
        await coordinator.settle()
        let bodies = center.requests.values.map(\.content.body)
        #expect(bodies.contains { $0.hasPrefix("Nag 31 of 120") })
        #expect(!bodies.contains { $0.hasPrefix("Nag 30 of 120") })
        #expect(bodies.contains { $0.hasPrefix("Some upcoming reminders") })
    }

    @Test func locationPermissionIsAskedForTheFirstPlaceOnly() async {
        let location = FakeLocation()
        location.access = .notDetermined
        let coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, location: location, now: { now })
        coordinator.start()
        await coordinator.settle()
        store.save(ReminderSpec(title: "Tea", trigger: .time(TimeTrigger(start: start(hoursFromNow: 1)))))
        await coordinator.settle()
        #expect(location.askCount == 0)
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        store.save(ReminderSpec(title: "Bins", trigger: .location(place)))
        await coordinator.settle()
        #expect(location.askCount == 1)
    }

    @Test func aChecklistReachesTheNotification() async throws {
        await started()
        await save(ReminderSpec(
            title: "Shop", notes: "- [ ] Milk\n- [x] Eggs", trigger: .time(TimeTrigger(start: start(hoursFromNow: 1)))))
        let content = try #require(center.requests.values.first?.content)
        #expect(content.categoryIdentifier == NotificationBuilder.checklistCategory)
        #expect(content.userInfo["notes"] as? String == "- [ ] Milk\n- [x] Eggs")
        #expect(AlertReference(userInfo: content.userInfo) != nil)
    }

    @Test func plainNotesStayOutOfTheNotification() async throws {
        await started()
        await save(ReminderSpec(title: "Shop", notes: "Just milk", trigger: .time(TimeTrigger(start: start(hoursFromNow: 1)))))
        let content = try #require(center.requests.values.first?.content)
        #expect(content.categoryIdentifier == NotificationBuilder.reminderCategory)
        #expect(content.userInfo["notes"] == nil)
    }

    @Test func theChecklistCategoryHasTheSameButtons() throws {
        let categories = NotificationBuilder.categories()
        let plain = try #require(categories.first { $0.identifier == NotificationBuilder.reminderCategory })
        let checklist = try #require(categories.first { $0.identifier == NotificationBuilder.checklistCategory })
        #expect(plain.actions.map(\.identifier) == checklist.actions.map(\.identifier))
    }

    @Test func ticksMadeOnANotificationReachTheReminder() async {
        var ticks: [ChecklistTick] = []
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, takeChecklistTicks: {
                defer { ticks = [] }
                return ticks
            })
        let spec = ReminderSpec(title: "Shop", notes: "- [ ] Milk\n- [ ] Eggs")
        store.save(spec)
        ticks = [ChecklistTick(reminderID: spec.id, itemIndex: 1, isChecked: true)]
        coordinator.start()
        await coordinator.settle()
        #expect(store.reminder(id: spec.id)?.notes == "- [ ] Milk\n- [x] Eggs")
    }

    @Test func aTickFromAnOutOfDateNotificationDoesntUndoOneMadeInTheApp() async {
        var ticks: [ChecklistTick] = []
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, takeChecklistTicks: {
                defer { ticks = [] }
                return ticks
            })
        let spec = ReminderSpec(title: "Shop", notes: "- [x] Milk")
        store.save(spec)
        ticks = [ChecklistTick(reminderID: spec.id, itemIndex: 0, isChecked: true)]
        coordinator.start()
        await coordinator.settle()
        #expect(store.reminder(id: spec.id)?.notes == "- [x] Milk")
    }

    @Test func tickingAChecklistReplacesItsNotification() async throws {
        await started()
        let spec = ReminderSpec(title: "Shop", notes: "- [ ] Milk\n- [ ] Eggs", trigger: .time(TimeTrigger(start: start(hoursFromNow: 1))))
        await save(spec)
        store.toggleChecklistItem(at: 1, reminderID: spec.id)
        await coordinator.settle()
        #expect(center.requests.count == 1)
        #expect(center.requests.values.first?.content.userInfo["notes"] as? String == "- [ ] Milk\n- [x] Eggs")
    }

    @Test func doneOnAnEveryTimePlaceLeavesItGoing() async {
        await started()
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home", repeats: true)
        let spec = ReminderSpec(title: "Bins", trigger: .location(place))
        await save(spec)
        await coordinator.handleResponse(
            actionIdentifier: NotificationBuilder.Action.done.rawValue,
            reference: AlertReference(reminderID: spec.id, occurrence: nil))
        #expect(store.reminder(id: spec.id)?.isCompleted == false)
        #expect(center.requests.count == 1)
        #expect(center.removedDelivered == [spec.id])
    }

    @Test func doneOnAOneTimePlaceFinishesIt() async {
        await started()
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        let spec = ReminderSpec(title: "Bins", trigger: .location(place))
        await save(spec)
        await coordinator.handleResponse(
            actionIdentifier: NotificationBuilder.Action.done.rawValue,
            reference: AlertReference(reminderID: spec.id, occurrence: nil))
        #expect(store.reminder(id: spec.id)?.isCompleted == true)
        #expect(center.requests.isEmpty)
    }

    @Test func theWidgetGetsTheNextRemindersAndTheDueCount() async throws {
        var published: [UpNextSnapshot] = []
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, publishUpNext: { published.append($0) })
        coordinator.start()
        await coordinator.settle()
        store.save(reminder("Later", hoursFromNow: 5))
        store.save(reminder("Sooner", hoursFromNow: 1))
        store.save(reminder("Missed", hoursFromNow: -2))
        store.save(ReminderSpec(title: "Someday"))
        await coordinator.settle()
        let snapshot = try #require(published.last)
        #expect(snapshot.items.map(\.title) == ["Sooner", "Later"])
        #expect(snapshot.items.first?.date == now.addingTimeInterval(3_600))
        #expect(snapshot.dueCount == 1)
    }

    @Test func theWidgetGetsEverythingInTheNextTwoDays() async throws {
        var published: [UpNextSnapshot] = []
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, publishUpNext: { published.append($0) })
        coordinator.start()
        await coordinator.settle()
        for hour in 1...12 { store.save(reminder("Today \(hour)", hoursFromNow: hour)) }
        for day in 3...12 { store.save(reminder("Later \(day)", hoursFromNow: day * 24)) }
        await coordinator.settle()
        let snapshot = try #require(published.last)
        // All of today's, however many, but only a few of the far-off ones beyond the first eight rows.
        #expect(snapshot.items.filter { $0.title.hasPrefix("Today") }.count == 12)
        #expect(snapshot.items.filter { $0.title.hasPrefix("Later") }.isEmpty)
    }

    @Test func aQuietSpellStillShowsWhatsNext() async throws {
        var published: [UpNextSnapshot] = []
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, publishUpNext: { published.append($0) })
        coordinator.start()
        await coordinator.settle()
        for day in 3...12 { store.save(reminder("Later \(day)", hoursFromNow: day * 24)) }
        await coordinator.settle()
        let snapshot = try #require(published.last)
        #expect(snapshot.items.count == 8)
    }

    @Test func aPreAlarmNotificationOffersOnlyDone() async throws {
        await started()
        let spec = ReminderSpec(title: "Tea", trigger: .time(TimeTrigger(start: start(hoursFromNow: 2), preAlarmMinutes: [15])))
        await save(spec)
        let categories = center.requests.values.map { ($0.content.body, $0.content.categoryIdentifier) }
        let preAlarm = try #require(categories.first { $0.0.contains("Coming up") })
        #expect(preAlarm.1 == NotificationBuilder.placeCategory)
        #expect(categories.contains { $0.1 == NotificationBuilder.reminderCategory })
    }

    @Test func theWidgetIsLeftAloneWhenNothingChanged() async {
        var count = 0
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, now: { now }, publishUpNext: { _ in count += 1 })
        coordinator.start()
        await coordinator.settle()
        store.save(reminder("Tea"))
        await coordinator.settle()
        let published = count
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(count == published)
    }

    @Test func allowingLocationPutsPlacesInAgain() async {
        let location = FakeLocation()
        location.access = .notDetermined
        let coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, location: location, now: { now })
        coordinator.start()
        await coordinator.settle()
        let place = LocationTrigger(latitude: 1, longitude: 2, radius: 100, placeName: "Home")
        store.save(ReminderSpec(title: "Bins", trigger: .location(place)))
        await coordinator.settle()
        #expect(location.askCount == 1)
        let added = center.addCount

        location.access = .allowed
        location.onChange?()
        await coordinator.settle()
        #expect(center.addCount == added + 1)
        #expect(center.requests.count == 1)
    }

    @Test func aLocationCallbackAtLaunchChangesNothing() async {
        let location = FakeLocation()
        let coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, location: location, now: { now })
        coordinator.start()
        await coordinator.settle()
        store.save(reminder("Tea"))
        await coordinator.settle()
        let added = center.addCount

        location.onChange?()
        await coordinator.settle()
        #expect(center.addCount == added)
    }

    @Test func aRunningTimerIsPlannedWithRestartOnItsNotification() async throws {
        let id = UUID()
        coordinator.timerEntries = {
            [TimerEntry(spec: TimerSpec(id: id, title: "Eggs", kind: .countdown(duration: 60)), run: TimerRunState().started(at: now))]
        }
        await started()
        let content = try #require(center.requests.values.first?.content)
        #expect(content.title == "Eggs")
        #expect(content.categoryIdentifier == NotificationBuilder.timerCategory)
        #expect(NotificationBuilder.timerID(in: content.userInfo) == id)
    }

    @Test func restartOnANotificationRestartsTheTimer() async {
        await started()
        let id = UUID()
        var restarted: [UUID] = []
        coordinator.restartTimer = { restarted.append($0) }
        await coordinator.handleResponse(
            actionIdentifier: NotificationBuilder.restartTimerAction, reference: nil, timerID: id)
        #expect(restarted == [id])
    }

    @Test func aSavedReminderReachesTheSystem() async {
        await started()
        await save(reminder("Tea"))
        #expect(center.titles == ["Tea"])
    }

    @Test func nothingChangedMeansNothingIsResent() async {
        await started()
        await save(reminder())
        let added = center.addCount
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(center.addCount == added)
    }

    @Test func aRebuildRemakesEverything() async {
        await started()
        await save(reminder())
        let added = center.addCount
        coordinator.requestReplan(rebuild: true)
        await coordinator.settle()
        #expect(center.addCount == added + 1)
        #expect(center.requests.count == 1)
    }

    @Test func editingATitleReplacesTheRequest() async {
        await started()
        var spec = reminder("Tea")
        await save(spec)
        spec.title = "Coffee"
        await save(spec)
        #expect(center.titles == ["Coffee"])
    }

    @Test func deletingRemovesTheRequest() async {
        await started()
        let spec = reminder()
        await save(spec)
        store.delete(id: spec.id)
        await coordinator.settle()
        #expect(center.requests.isEmpty)
    }

    @Test func aToDoHasNothingToSchedule() async {
        await started()
        await save(ReminderSpec(title: "Someday"))
        #expect(center.requests.isEmpty)
    }

    @Test func manyQuickChangesLandOnTheLatest() async {
        await started()
        var spec = reminder("Draft")
        for number in 1...5 {
            spec.title = "Draft \(number)"
            store.save(spec)
        }
        await coordinator.settle()
        #expect(center.titles == ["Draft 5"])
    }

    @Test func aRepeatingReminderIsOneRepeatingRequest() async throws {
        await started()
        await save(reminder(rule: .daily))
        let request = try #require(center.requests.values.first)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(center.requests.count == 1)
        #expect(trigger.repeats)
        #expect(trigger.dateComponents.calendar?.identifier == .gregorian)
        #expect(trigger.dateComponents.year == nil)
    }

    @Test func aOneOffFiresAtItsMoment() async throws {
        await started()
        await save(reminder(hoursFromNow: 2))
        let request = try #require(center.requests.values.first)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents.date == now.addingTimeInterval(7_200))
    }

    @Test func requestsCarryWhatTheActionsNeed() async throws {
        await started()
        var spec = reminder()
        spec.soundID = "bell-classic"
        await save(spec)
        let content = try #require(center.requests.values.first?.content)
        #expect(content.categoryIdentifier == NotificationBuilder.reminderCategory)
        #expect(content.threadIdentifier == spec.id.uuidString)
        let reference = try #require(AlertReference(userInfo: content.userInfo))
        #expect(reference.reminderID == spec.id)
        #expect(reference.occurrence == start(hoursFromNow: 1))
    }

    @Test func aReminderPlaysEvokesOwnSoundUnlessItAsksForTheSystems() async throws {
        await started()
        var spec = reminder()
        await save(spec)
        #expect(center.requests.values.first?.content.sound == UNNotificationSound(named: UNNotificationSoundName("bell-classic.caf")))
        spec.soundID = SoundID.system
        await save(spec)
        #expect(center.requests.count == 1)
        #expect(center.requests.values.first?.content.sound == UNNotificationSound.default)
    }

    /// A request queued before the default sound changed still has the old sound in it.
    @Test func aRequestWithAnOutdatedSoundIsReplaced() async throws {
        await started()
        await save(reminder())
        let current = try #require(center.requests.first)
        center.removePending([current.key])
        try await center.add(UNNotificationRequest(
            identifier: String(current.key.prefix(UUID().uuidString.count)), content: UNNotificationContent(),
            trigger: current.value.trigger))
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(Array(center.requests.keys) == [current.key])
    }

    @Test func aReferenceSurvivesWithoutAnOccurrence() throws {
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(AlertReference(userInfo: reference.userInfo) == reference)
    }

    /// The second 1:00 on the night the clocks go back has to come back as the second, or Done and Snooze on its alert
    /// would act on the first.
    @Test func theSecondRunThroughARepeatedHourSurvivesTheRoundTrip() throws {
        let first = LocalDateTime(year: 2030, month: 10, day: 27, hour: 1, minute: 30)
        var second = first
        second.isSecondInstance = true
        for occurrence in [first, second] {
            let reference = AlertReference(reminderID: UUID(), occurrence: occurrence)
            #expect(AlertReference(userInfo: reference.userInfo) == reference)
            #expect(AlertReference(token: reference.token) == reference)
        }
        let id = UUID()
        #expect(AlertReference(reminderID: id, occurrence: first).token != AlertReference(reminderID: id, occurrence: second).token)
    }

    /// Notifications and alarms set by an earlier version still have five numbers, and must read as they always did.
    @Test func olderReferencesWithFiveNumbersStillRead() throws {
        let id = UUID()
        let expected = AlertReference(reminderID: id, occurrence: LocalDateTime(year: 2030, month: 6, day: 10, hour: 9, minute: 5))
        #expect(AlertReference(userInfo: ["reminderID": id.uuidString, "occurrence": [2030, 6, 10, 9, 5]]) == expected)
        #expect(AlertReference(token: "\(id.uuidString),2030,6,10,9,5") == expected)
        // And a first-time occurrence is still written that way, so nothing already set needs replacing.
        #expect(expected.token == "\(id.uuidString),2030,6,10,9,5")
        #expect(expected.userInfo["occurrence"] as? [Int] == [2030, 6, 10, 9, 5])
    }

    @Test func userInfoFromElsewhereIsIgnored() {
        #expect(AlertReference(userInfo: ["reminderID": "nonsense"]) == nil)
        #expect(AlertReference(userInfo: [:]) == nil)
    }

    @Test func doneFromANotificationStopsTheNags() async {
        await started()
        let spec = reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 3))
        await save(spec)
        #expect(center.requests.count == 4)
        await coordinator.handleResponse(
            actionIdentifier: NotificationBuilder.Action.done.rawValue,
            reference: AlertReference(reminderID: spec.id, occurrence: start(hoursFromNow: 1)))
        #expect(center.requests.isEmpty)
        #expect(center.removedDelivered == [spec.id])
    }

    @Test func snoozeButtonsMoveTheReminderAndReschedule() async throws {
        await started()
        let spec = reminder(hoursFromNow: -1)
        await save(spec)
        #expect(center.requests.isEmpty)
        await coordinator.handleResponse(
            actionIdentifier: NotificationBuilder.Action.snooze15.rawValue,
            reference: AlertReference(reminderID: spec.id, occurrence: start(hoursFromNow: -1)))
        let trigger = try #require(center.requests.values.first?.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.date == now.addingTimeInterval(900))
        #expect(store.occurrenceStates().first?.snoozedUntil == now.addingTimeInterval(900))
    }

    @Test func tappingANotificationOpensThePopUp() async {
        await started()
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        await coordinator.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, reference: reference)
        #expect(coordinator.popup == reference)
    }

    @Test func tappingANotificationBehindAnOpenSheetLeavesNoPopUpWaiting() async {
        let sheet = SheetFlag()
        sheet.isShowing = true
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, isSheetShowing: { sheet.isShowing })
        coordinator.start()
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        await coordinator.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, reference: reference)
        #expect(coordinator.popup == nil)
        // Once the sheet has gone, the next alert can have its pop-up.
        sheet.isShowing = false
        _ = coordinator.alertArrivedInForeground(reference)
        await coordinator.settle()
        #expect(coordinator.popup == reference)
    }

    @Test func tappingAnotherNotificationReplacesThePopUp() async {
        let sheet = SheetFlag()
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, isSheetShowing: { sheet.isShowing })
        coordinator.start()
        _ = coordinator.alertArrivedInForeground(AlertReference(reminderID: UUID(), occurrence: nil))
        sheet.isShowing = true
        let second = AlertReference(reminderID: UUID(), occurrence: nil)
        await coordinator.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, reference: second)
        #expect(coordinator.popup == second)
    }

    @Test func thePopUpOpensInTheWindowInFrontAndStaysThere() async {
        await started()
        let first = UUID()
        let second = UUID()
        coordinator.windowBecameActive(first)
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(coordinator.popupWindow == first)
        coordinator.windowBecameActive(second)
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(coordinator.popupWindow == first)
        coordinator.windowClosed(first)
        #expect(coordinator.popupWindow == second)
    }

    @Test func aWindowInTheBackgroundHandsThePopUpToOneStillOnScreen() async {
        await started()
        let first = UUID()
        let second = UUID()
        coordinator.windowBecameActive(first)
        coordinator.windowBecameActive(second)
        coordinator.windowWentToBackground(second)
        // The window that went away isn't the one in front any more, even though it was the last to come forward.
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(coordinator.popupWindow == first)
        coordinator.windowBecameActive(second)
        coordinator.windowWentToBackground(first)
        #expect(coordinator.popupWindow == second)
    }

    /// The iPhone case: one window, which keeps the pop-up while the app is away and has it again on return.
    @Test func aLoneWindowKeepsItsPopUpWhileInTheBackground() async {
        await started()
        let window = UUID()
        coordinator.windowBecameActive(window)
        coordinator.windowWentToBackground(window)
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        coordinator.popup = reference
        #expect(coordinator.popupWindow == window)
        coordinator.windowBecameActive(window)
        #expect(coordinator.popupWindow == window)
        #expect(coordinator.popup == reference)
    }

    @Test func aPopUpThatOpensBeforeAnyWindowGoesToTheFirstToComeForward() async {
        await started()
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(coordinator.popupWindow == nil)
        let first = UUID()
        coordinator.windowBecameActive(first)
        #expect(coordinator.popupWindow == first)
        // Another window coming forward later doesn't take it as well.
        coordinator.windowBecameActive(UUID())
        #expect(coordinator.popupWindow == first)
    }

    @Test func closingThePopUpsWindowNeverLeavesItWithNoOwnerWhileOthersAreOpen() async {
        await started()
        let first = UUID()
        let second = UUID()
        let third = UUID()
        coordinator.windowBecameActive(first)
        coordinator.windowBecameActive(second)
        coordinator.windowBecameActive(third)
        coordinator.windowWentToBackground(second)
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(coordinator.popupWindow == third)
        // Goes to the window on screen, not the one more recently in front that's now in the background.
        coordinator.windowClosed(third)
        #expect(coordinator.popupWindow == first)
        coordinator.windowClosed(first)
        #expect(coordinator.popupWindow == second)
        // A window in the background was all that was left, so the next one to come forward takes it.
        coordinator.windowBecameActive(first)
        #expect(coordinator.popupWindow == first)
    }

    @Test func closingThePopUpClearsItsWindow() async {
        await started()
        let window = UUID()
        coordinator.windowBecameActive(window)
        coordinator.popup = AlertReference(reminderID: UUID(), occurrence: nil)
        coordinator.popup = nil
        #expect(coordinator.popupWindow == nil)
    }

    @Test func swipingOneAwayChangesNothing() async {
        await started()
        let spec = reminder()
        await save(spec)
        await coordinator.handleResponse(
            actionIdentifier: UNNotificationDismissActionIdentifier,
            reference: AlertReference(reminderID: spec.id, occurrence: nil))
        #expect(store.occurrenceStates().isEmpty)
        #expect(store.reminder(id: spec.id)?.isCompleted == false)
        #expect(coordinator.popup == nil)
    }

    @Test func anAlertInTheForegroundOpensThePopUpInsteadOfABanner() async {
        await started()
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        let options = coordinator.alertArrivedInForeground(reference)
        await coordinator.settle()
        #expect(coordinator.popup == reference)
        #expect(!options.contains(.banner))
        #expect(options.contains(.sound))
    }

    @Test func aSheetThatsAlreadyUpGetsABannerInstead() async {
        let coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, isSheetShowing: { true })
        coordinator.start()
        let options = coordinator.alertArrivedInForeground(AlertReference(reminderID: UUID(), occurrence: nil))
        await coordinator.settle()
        #expect(coordinator.popup == nil)
        #expect(options.contains(.banner))
    }

    @Test func aNagForThePopUpOnScreenDoesntAddABanner() async {
        let sheet = SheetFlag()
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, isSheetShowing: { sheet.isShowing })
        coordinator.start()
        let reference = AlertReference(reminderID: UUID(), occurrence: nil)
        _ = coordinator.alertArrivedInForeground(reference)
        sheet.isShowing = true
        let nag = coordinator.alertArrivedInForeground(reference)
        await coordinator.settle()
        #expect(!nag.contains(.banner))
        #expect(nag.contains(.sound))
    }

    @Test func anotherReminderWhileThePopUpIsUpGetsABanner() async {
        let sheet = SheetFlag()
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, isSheetShowing: { sheet.isShowing })
        coordinator.start()
        let first = AlertReference(reminderID: UUID(), occurrence: nil)
        _ = coordinator.alertArrivedInForeground(first)
        sheet.isShowing = true
        let second = coordinator.alertArrivedInForeground(AlertReference(reminderID: UUID(), occurrence: nil))
        await coordinator.settle()
        #expect(second.contains(.banner))
        #expect(coordinator.popup == first)
    }

    @Test func anAlertWithNoReminderBehindItIsJustABanner() async {
        await started()
        let options = coordinator.alertArrivedInForeground(nil)
        await coordinator.settle()
        #expect(options.contains(.banner))
        #expect(coordinator.popup == nil)
    }

    @Test func moreRemindersThanIOSWillHoldLeaveAWarningInTheLastSlot() async throws {
        await started()
        for hour in 1...70 {
            store.save(reminder("Reminder \(hour)", hoursFromNow: hour))
        }
        await coordinator.settle()
        #expect(center.requests.count <= 64)
        #expect(coordinator.lastPlan?.isTruncated == true)
        #expect(center.titles.contains("Reminder 1"))
        #expect(!center.titles.contains("Reminder 70"))
        // The last thing to fire tells you to open the app, which schedules the rest.
        let last = try #require(center.requests.values.max {
            ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantPast
                < ($1.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantPast
        })
        #expect(last.content.title.contains("Evoke") || last.content.body.contains("Evoke"))
        #expect(AlertReference(userInfo: last.content.userInfo) == nil)
    }

    @Test func permissionIsAskedOnlyWhenThereIsSomethingToAlertAbout() async {
        center.status = .notDetermined
        await started()
        #expect(center.askCount == 0)
        await save(reminder())
        #expect(center.askCount == 1)
        #expect(coordinator.notificationAccess == .allowed)
    }

    @Test func aRefusalIsRemembered() async {
        center.status = .notDetermined
        center.statusAfterAsking = .denied
        await started()
        await save(reminder())
        #expect(coordinator.notificationAccess == .denied)
        await save(reminder("Another"))
        #expect(center.askCount == 1)
    }

    @Test func alertsThatPassWhileThePermissionQuestionIsUpArentScheduled() async {
        var current = now
        let coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, now: { current })
        center.status = .notDetermined
        center.onAsk = { current = current.addingTimeInterval(7_200) }
        coordinator.start()
        await coordinator.settle()
        // Goes off in an hour, then nags at 2, 3 and 4 hours.
        store.save(reminder(hoursFromNow: 1, nag: Nag(intervalMinutes: 60, maxDurationMinutes: 180)))
        await coordinator.settle()
        let dates = center.requests.values.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.date }
        #expect(dates.sorted() == [now.addingTimeInterval(3 * 3_600), now.addingTimeInterval(4 * 3_600)])
    }

}

@MainActor
struct AlarmSchedulingTests {
    let container: ModelContainer
    let store: ReminderStore
    let settings: AppSettings
    let center = FakeCenter()
    let alarms = FakeAlarms()
    let coordinator: AlertCoordinator
    let calendar = Calendar.reminders()
    let now: Date

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        store = ReminderStore(context: container.mainContext)
        settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)")))
        let fixed = LocalDateTime(year: 2030, month: 6, day: 10, hour: 9).date(in: calendar)
        now = fixed
        coordinator = AlertCoordinator.forTesting(store: store, settings: settings, center: center, alarms: alarms, now: { fixed })
    }

    private func alarmReminder(_ title: String = "Tea", hoursFromNow hours: Int = 1, rule: RecurrenceRule? = nil, nag: Nag? = nil) -> ReminderSpec {
        let start = LocalDateTime(now.addingTimeInterval(TimeInterval(hours * 3_600)), calendar: calendar)
        return ReminderSpec(
            title: title, trigger: .time(TimeTrigger(start: start, recurrence: rule, nag: nag)), alertStyle: .alarm, snoozeMinutes: 7)
    }

    private func started() async {
        coordinator.start()
        await coordinator.settle()
    }

    private func save(_ spec: ReminderSpec) async {
        store.save(spec)
        await coordinator.settle()
    }

    @Test func anAlarmReminderBecomesAnAlarmNotANotification() async throws {
        await started()
        let spec = alarmReminder()
        await save(spec)
        #expect(alarms.titles == ["Tea"])
        #expect(center.requests.isEmpty)
        let request = try #require(alarms.requests.values.first)
        #expect(request.when == .date(now.addingTimeInterval(3_600)))
        #expect(request.button == .snooze(420))
        #expect(request.stopFinishesReminder)
        #expect(request.reference?.reminderID == spec.id)
    }

    @Test func aNaggingAlarmOffersDoneAndStopOnlySilencesIt() async throws {
        await started()
        await save(alarmReminder(nag: Nag(intervalMinutes: 5, maxDurationMinutes: 15)))
        #expect(alarms.requests.count == 4)
        for request in alarms.requests.values {
            #expect(request.button == .done)
            #expect(!request.stopFinishesReminder)
        }
    }

    @Test func aPreAlarmSaysWhatItsForAndStopDoesntFinishTheReminder() async throws {
        await started()
        let start = LocalDateTime(now.addingTimeInterval(3_600), calendar: calendar)
        await save(ReminderSpec(title: "Tea", trigger: .time(TimeTrigger(start: start, preAlarmMinutes: [15])), alertStyle: .alarm))
        let preAlarm = try #require(alarms.requests.values.first { $0.button == nil })
        #expect(preAlarm.title == "Tea (Coming up in 15 min)")
        #expect(!preAlarm.stopFinishesReminder)
    }

    @Test func aWeeklyRepeatIsOneRepeatingAlarm() async throws {
        await started()
        await save(alarmReminder(rule: .weekdays))
        #expect(alarms.requests.count == 1)
        let request = try #require(alarms.requests.values.first)
        #expect(request.when == .weekly(.weekdays, hour: 10, minute: 0))
    }

    @Test func nothingChangedMeansNothingIsRescheduled() async {
        await started()
        await save(alarmReminder())
        let first = alarms.requests.keys.sorted { $0.uuidString < $1.uuidString }
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(alarms.requests.keys.sorted { $0.uuidString < $1.uuidString } == first)
        #expect(alarms.cancelled.isEmpty)
    }

    @Test func editingCancelsTheOldAlarm() async {
        await started()
        var spec = alarmReminder("Tea")
        await save(spec)
        spec.title = "Coffee"
        await save(spec)
        #expect(alarms.titles == ["Coffee"])
        #expect(alarms.cancelled.count == 1)
    }

    @Test func doneCancelsTheRemainingNagAlarms() async {
        await started()
        let spec = alarmReminder(hoursFromNow: -1, nag: Nag(intervalMinutes: 30, maxDurationMinutes: 120))
        await save(spec)
        #expect(alarms.requests.count == 2)
        await coordinator.markDone(spec.id)
        await coordinator.settle()
        #expect(alarms.requests.isEmpty)
    }

    @Test func aRingingAlarmIsLeftAlone() async throws {
        await started()
        let spec = alarmReminder()
        await save(spec)
        let id = try #require(alarms.held.keys.first)
        alarms.held[id]?.state = .ringing
        store.delete(id: spec.id)
        await coordinator.settle()
        #expect(alarms.cancelled.isEmpty)
        #expect(alarms.held[id] != nil)
    }

    @Test func aRepeatingAlarmDeletedWhileRingingIsRemovedOnceItStops() async throws {
        await started()
        let spec = alarmReminder(rule: .weekdays)
        await save(spec)
        let id = try #require(alarms.held.keys.first)
        alarms.held[id]?.state = .ringing
        store.delete(id: spec.id)
        await coordinator.settle()
        #expect(alarms.held[id] != nil)
        alarms.held[id]?.state = .waiting
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(alarms.held[id] == nil)
    }

    @Test func alarmsItDidntSetAreLeftAlone() async {
        await started()
        let labAlarm = ExistingAlarm(id: UUID(), state: .waiting)
        alarms.held[labAlarm.id] = labAlarm
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(alarms.held[labAlarm.id] != nil)
        #expect(alarms.cancelled.isEmpty)
    }

    @Test func alarmsItSetSurviveARelaunchInItsRecords() async throws {
        await started()
        let spec = alarmReminder()
        await save(spec)
        let id = try #require(alarms.held.keys.first)
        let relaunched = AlertCoordinator.forTesting(store: store, settings: settings, center: center, alarms: alarms, now: { self.now })
        relaunched.start()
        await relaunched.settle()
        store.onChange = nil
        store.delete(id: spec.id)
        relaunched.requestReplan()
        await relaunched.settle()
        #expect(alarms.cancelled == [id])
    }

    @Test func aRefusedAlarmGoesOutAsANotification() async {
        await started()
        alarms.refusesEverything = true
        await save(alarmReminder("Tea"))
        #expect(alarms.requests.isEmpty)
        #expect(center.titles == ["Tea"])
        #expect(coordinator.refusedAlarmCount == 1)
    }

    @Test func aRefusedAlarmIsTriedAgainNextTime() async {
        await started()
        alarms.refusesEverything = true
        await save(alarmReminder("Tea"))
        alarms.refusesEverything = false
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(alarms.titles == ["Tea"])
        #expect(center.requests.isEmpty)
        #expect(coordinator.refusedAlarmCount == 0)
    }

    @Test func deniedAlarmsArriveAsNotifications() async {
        alarms.access = .denied
        await started()
        await save(alarmReminder("Tea"))
        #expect(alarms.requests.isEmpty)
        #expect(center.titles == ["Tea"])
        #expect(coordinator.alarmAccess == .denied)
        #expect(coordinator.lastPlan?.alarmFallbackCount == 1)
    }

    /// What iOS before 26.1 reports, having no alarms: nothing is asked, and the alarm arrives as a notification.
    @Test func withoutAlarmsInIOSAnAlarmReminderArrivesAsANotification() async {
        alarms.access = .unavailable
        alarms.accessAfterAsking = .allowed
        await started()
        await save(alarmReminder("Tea"))
        #expect(alarms.askCount == 0)
        #expect(alarms.requests.isEmpty)
        #expect(center.titles == ["Tea"])
        #expect(coordinator.alarmAccess == .unavailable)
        #expect(coordinator.lastPlan?.alarmFallbackCount == 1)
    }

    @Test func theStandInForOlderIOSHasNoAlarms() async {
        let client = NoAlarmClient()
        #expect(client.access == .unavailable)
        #expect(await client.requestAccess() == .unavailable)
        #expect(client.alarms().isEmpty)
        #expect(!AlarmAccess.unavailable.canRing)
    }

    @Test func permissionIsAskedForTheFirstAlarmReminderOnly() async {
        alarms.access = .notDetermined
        await started()
        await save(ReminderSpec(title: "Plain", trigger: .time(TimeTrigger(start: LocalDateTime(now.addingTimeInterval(3_600), calendar: calendar)))))
        #expect(alarms.askCount == 0)
        await save(alarmReminder())
        #expect(alarms.askCount == 1)
        #expect(coordinator.alarmAccess == .allowed)
        #expect(alarms.requests.count == 1)
    }

    /// One whose clock can move, set up with a single alarm reminder an hour away.
    private func scheduledAlarm(
        isAppActive: @escaping @MainActor () -> Bool = { true }, clock: @escaping () -> Date
    ) async throws -> (AlertCoordinator, ReminderSpec, UUID) {
        let coordinator = AlertCoordinator.forTesting(
            store: store, settings: settings, center: center, alarms: alarms, now: clock, isAppActive: isAppActive)
        coordinator.start()
        await coordinator.settle()
        let spec = alarmReminder()
        store.save(spec)
        await coordinator.settle()
        return (coordinator, spec, try #require(alarms.held.keys.first))
    }

    @Test func aRingingAlarmGetsThePopUpUntilItsStoppedOnIOSsScreen() async throws {
        var clock = now
        let (coordinator, spec, id) = try await scheduledAlarm { clock }
        // Past its time, it has left the plan: only iOS still has it.
        clock = now.addingTimeInterval(3_605)
        alarms.held[id]?.state = .ringing
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(coordinator.popup?.reminderID == spec.id)

        alarms.held[id] = nil
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(coordinator.popup == nil)
    }

    @Test func aRingingAlarmWaitsForTheAppToBeOpenBeforeItsPopUp() async throws {
        let app = AppFlag()
        let (coordinator, spec, id) = try await scheduledAlarm(isAppActive: { app.isActive }) { self.now }
        alarms.held[id]?.state = .ringing
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(coordinator.popup == nil)

        app.isActive = true
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(coordinator.popup?.reminderID == spec.id)
    }

    @Test func movingARingingAlarmKeepsItsPopUpOpen() async throws {
        var clock = now
        let (coordinator, spec, id) = try await scheduledAlarm { clock }
        clock = now.addingTimeInterval(3_605)
        alarms.held[id]?.state = .ringing
        coordinator.requestReplan()
        await coordinator.settle()
        #expect(await coordinator.shift(spec.id, by: .hourLater))
        await coordinator.settle()
        #expect(alarms.stopped.contains(id))
        #expect(coordinator.popup?.reminderID == spec.id)
    }

    @Test func doneInTheAppSilencesItsRingingAlarm() async throws {
        let (coordinator, spec, id) = try await scheduledAlarm { self.now }
        alarms.held[id]?.state = .ringing
        await coordinator.finishAlert(AlertReference(reminderID: spec.id, occurrence: nil))
        #expect(alarms.stopped == [id])
        #expect(store.reminder(id: spec.id)?.isCompleted == true)
    }

    @Test func snoozeOnARingingAlarmStopsItAndSetsAnotherForLater() async throws {
        var clock = now
        let (coordinator, spec, id) = try await scheduledAlarm { clock }
        let reference = try #require(alarms.requests[id]?.reference)
        clock = now.addingTimeInterval(3_605)
        alarms.held[id]?.state = .ringing
        await coordinator.snoozeAlarm(id, reference: reference, minutes: 7)
        #expect(alarms.stopped.contains(id))
        let again = try #require(alarms.requests.values.first { $0.id != id })
        #expect(again.when == .date(clock.addingTimeInterval(420)))
        #expect(again.button == .snooze(420))
        #expect(store.occurrenceStates().first { $0.reminderID == spec.id }?.snoozedUntil == clock.addingTimeInterval(420))
    }

    @Test func aRepeatingRequestIsReplacedInANewTimeZone() throws {
        let newYork = Calendar.reminders(timeZone: try #require(TimeZone(identifier: "America/New_York")))
        let london = Calendar.reminders(timeZone: try #require(TimeZone(identifier: "Europe/London")))
        let start = LocalDateTime(Date.now.addingTimeInterval(3_600), calendar: newYork)
        let spec = ReminderSpec(title: "Pills", trigger: .time(TimeTrigger(start: start, recurrence: .daily)))
        let alert = try #require(AlertPlanner.plan(PlannerInput(reminders: [spec], now: .now, calendar: newYork)).alerts.first {
            if case .repeating = $0.trigger { return true }
            return false
        })
        let before = NotificationBuilder.requests(for: alert, calendar: newYork).map(\.identifier)
        let after = NotificationBuilder.requests(for: alert, calendar: london).map(\.identifier)
        #expect(!before.isEmpty)
        #expect(Set(before).isDisjoint(with: after))
        #expect(NotificationBuilder.requests(for: alert, calendar: newYork).map(\.identifier) == before)
    }

    @Test func aReferenceSurvivesAsAToken() throws {
        let occurrence = LocalDateTime(year: 2030, month: 6, day: 10, hour: 9, minute: 5)
        let reference = AlertReference(reminderID: UUID(), occurrence: occurrence)
        #expect(AlertReference(token: reference.token) == reference)
        let plain = AlertReference(reminderID: UUID(), occurrence: nil)
        #expect(AlertReference(token: plain.token) == plain)
        #expect(AlertReference(token: "nonsense") == nil)
    }
}

/// Runs for real in the Simulator: only scheduling is refused there, not building what would be scheduled.
struct AlarmPresentationTests {
    private func request(title: String, button: AlarmRequest.Button?) throws -> AlarmRequest {
        var alert = try #require(sampleAlert())
        alert.title = title
        var request = try #require(AlarmRequest(alert: alert))
        request.button = button
        return request
    }

    private func sampleAlert() -> PlannedAlert? {
        let calendar = Calendar.reminders()
        let spec = ReminderSpec(title: "Tea", trigger: .time(TimeTrigger(start: LocalDateTime(Date.now.addingTimeInterval(3_600), calendar: calendar))), alertStyle: .alarm)
        return AlertPlanner.plan(PlannerInput(reminders: [spec], now: .now, calendar: calendar)).alerts.first
    }

    /// Far too long to fit, whatever the alarm shows.
    private let long = String(repeating: "A long reminder title. ", count: 200)

    @available(iOS 26.1, *)
    @Test(arguments: [AlarmRequest.Button.snooze(600), .done])
    func everyPresentationFitsUnderTheLimit(button: AlarmRequest.Button) throws {
        let attributes = AlarmPresentationBuilder.attributes(for: try request(title: long, button: button))
        #expect(AlarmPresentationBuilder.size(of: attributes) <= AlarmPresentationBuilder.sizeLimit)
    }

    @available(iOS 26.1, *)
    @Test func aShortTitleIsLeftAlone() throws {
        let attributes = AlarmPresentationBuilder.attributes(for: try request(title: "Tea", button: .snooze(600)))
        #expect(attributes.presentation.alert.title.key == "Tea")
    }

    @available(iOS 26.1, *)
    @Test func aLongTitleIsCutWithAnEllipsis() throws {
        let attributes = AlarmPresentationBuilder.attributes(for: try request(title: long, button: .snooze(600)))
        let title = attributes.presentation.alert.title.key
        #expect(title.hasSuffix("…"))
        #expect(title.hasPrefix("A long reminder"))
    }

    /// A countdown would put a Live Activity on the Lock Screen, which a reminder has no use for.
    @available(iOS 26.1, *)
    @Test(arguments: [AlarmRequest.Button.snooze(600), .done])
    func aReminderAlarmNeverCountsDown(button: AlarmRequest.Button) throws {
        let request = try request(title: "Tea", button: button)
        let attributes = AlarmPresentationBuilder.attributes(for: request)
        #expect(attributes.presentation.countdown == nil)
        #expect(attributes.presentation.alert.secondaryButtonBehavior == .custom)
        #expect(SystemAlarmClient.countdown(for: request) == nil)
    }

    @available(iOS 26.1, *)
    @Test func snoozeSaysForHowLong() throws {
        let attributes = AlarmPresentationBuilder.attributes(for: try request(title: "Tea", button: .snooze(600)))
        #expect(attributes.presentation.alert.secondaryButton?.text.key == "Snooze 10 min")
    }

    @available(iOS 26.1, *)
    @Test func aTimerStillCountsDownAndRepeats() {
        let request = AlarmRequest(
            id: UUID(), timerID: UUID(), title: "Time's up · 5 min timer", countdownTitle: "Eggs", when: .countdown(300),
            button: .repeat(300), soundID: SoundID.appDefault)
        let countdown = SystemAlarmClient.countdown(for: request)
        #expect(countdown?.preAlert == 300)
        #expect(countdown?.postAlert == 300)
    }

    @available(iOS 26.1, *)
    @Test func alarmsPreferTheLongVersionOfASound() throws {
        var alert = try #require(sampleAlert())
        alert.soundID = "bell-classic"
        #expect(AlarmRequest(alert: alert)?.soundFile == "bell-classic-alarm.caf")
        alert.soundID = SoundID.appDefault
        #expect(AlarmRequest(alert: alert)?.soundFile == "bell-classic-alarm.caf")
        alert.soundID = SoundID.system
        #expect(AlarmRequest(alert: alert)?.soundFile == nil)
    }
}
