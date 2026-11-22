import AVFoundation
import Foundation
import ReminderCore
import SwiftData
import Testing
@testable import Nudge

@MainActor
struct ReminderStoreTests {
    let container: ModelContainer
    let store: ReminderStore
    let calendar = Calendar.reminders()

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        store = ReminderStore(context: container.mainContext)
    }

    private func dailyReminder(startingDaysAgo days: Int) -> ReminderSpec {
        let start = LocalDateTime(Date.now.addingTimeInterval(-TimeInterval(days) * 86_400), calendar: calendar)
        return ReminderSpec(title: "Pills", trigger: .time(TimeTrigger(start: start, recurrence: .daily)))
    }

    @Test func aSavedReminderComesBackWhole() {
        let spec = ReminderSpec(title: "Tea", notes: "- [ ] Milk", snoozeMinutes: 25)
        store.save(spec)
        #expect(store.reminders() == [spec])
    }

    @Test func savingAnExistingIDReplacesRatherThanAdds() {
        var spec = ReminderSpec(title: "Tea")
        store.save(spec)
        spec.title = "Coffee"
        store.save(spec)
        #expect(store.reminders().map(\.title) == ["Coffee"])
    }

    @Test func queryableFieldsFollowTheSpec() throws {
        let category = UUID()
        var spec = ReminderSpec(title: "Tea", categoryID: category)
        store.save(spec)
        spec.isCompleted = true
        store.save(spec)
        let item = try #require(try container.mainContext.fetch(FetchDescriptor<ReminderItem>()).first)
        #expect(item.title == "Tea")
        #expect(item.isDone)
        #expect(item.categoryID == category)
    }

    @Test func aDamagedSpecStillShowsTheReminder() throws {
        let spec = ReminderSpec(title: "Tea")
        store.save(spec)
        let item = try #require(try container.mainContext.fetch(FetchDescriptor<ReminderItem>()).first)
        item.specData = Data("not json".utf8)
        #expect(store.reminder(id: spec.id)?.title == "Tea")
    }

    @Test func doneOnARepeatingReminderLeavesItActive() {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        #expect(store.reminder(id: spec.id)?.isCompleted == false)
        #expect(store.occurrenceStates().count == 1)
        #expect(store.status(of: spec).section != .due)
    }

    @Test func reopeningAnOccurrenceMakesItDueAgainAndKeepsTheRest() throws {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        let earlier = try #require(store.status(of: spec).occurrence?.local).adding(minutes: -1_440)
        store.markDone(id: spec.id, occurrence: earlier)
        store.markDone(id: spec.id)
        let latest = try #require(store.occurrenceStates().first { $0.occurrence != earlier }?.occurrence)
        store.reopen(id: spec.id, occurrence: latest)
        #expect(store.status(of: spec).section == .due)
        #expect(store.occurrenceStates().filter { $0.doneAt != nil }.map(\.occurrence) == [earlier])
    }

    @Test func doneTwiceOnTheSameOccurrenceKeepsOneRecord() {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        let occurrence = store.status(of: spec).occurrence?.local
        store.markDone(id: spec.id, occurrence: occurrence)
        store.markDone(id: spec.id, occurrence: occurrence)
        #expect(store.occurrenceStates().count == 1)
    }

    @Test func snoozingUpdatesTheSameRecord() throws {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.snooze(id: spec.id, until: .now.addingTimeInterval(600))
        store.snooze(id: spec.id, until: .now.addingTimeInterval(1_200))
        #expect(store.occurrenceStates().count == 1)
        #expect(try #require(store.occurrenceStates().first).snoozeCount == 2)
    }

    @Test func changingTheScheduleForgetsOccurrences() {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        var moved = store.reminder(id: spec.id)!
        moved.trigger = dailyReminder(startingDaysAgo: 2).trigger
        store.save(moved)
        #expect(store.occurrenceStates().isEmpty)
    }

    @Test func changingOnlyTheExtraAlertsKeepsOccurrences() throws {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        let before = store.status(of: spec)
        var edited = try #require(store.reminder(id: spec.id))
        guard case .time(var trigger) = edited.trigger else { Issue.record("Not a time trigger"); return }
        trigger.preAlarmMinutes = [10]
        trigger.nag = Nag(intervalMinutes: 5, maxDurationMinutes: 60)
        edited.trigger = .time(trigger)
        store.save(edited)
        #expect(store.occurrenceStates().count == 1)
        #expect(store.status(of: edited).section == before.section)
    }

    @Test func editingTheTitleKeepsOccurrences() {
        var spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        spec.title = "Vitamins"
        store.save(spec)
        #expect(store.occurrenceStates().count == 1)
    }

    @Test func reopeningClearsTheCompletionAndHistory() {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        var finished = store.reminder(id: spec.id)!
        finished.isCompleted = true
        finished.completedAt = .now
        store.save(finished)
        store.reopen(id: spec.id)
        let reopened = store.reminder(id: spec.id)
        #expect(reopened?.isCompleted == false)
        #expect(reopened?.completedAt == nil)
        #expect(store.occurrenceStates().isEmpty)
        #expect(store.status(of: spec).section == .due)
    }

    @Test func deletingAReminderRemovesItsRecords() {
        let spec = dailyReminder(startingDaysAgo: 3)
        store.save(spec)
        store.markDone(id: spec.id)
        store.delete(id: spec.id)
        #expect(store.reminders().isEmpty)
        #expect(store.occurrenceStates().isEmpty)
    }

    @Test func tickingAChecklistItemSaves() {
        let spec = ReminderSpec(title: "Shop", notes: "- [ ] Milk\n- [ ] Eggs")
        store.save(spec)
        store.toggleChecklistItem(at: 1, reminderID: spec.id)
        #expect(store.reminder(id: spec.id)?.notes == "- [ ] Milk\n- [x] Eggs")
    }

    @Test func deletingACategoryKeepsItsReminders() {
        let category = CategorySpec(name: "Work", colorHex: "#007AFF", symbolName: "briefcase.fill")
        store.save(category)
        let spec = ReminderSpec(title: "Report", categoryID: category.id)
        store.save(spec)
        store.deleteCategory(id: category.id)
        #expect(store.categories().isEmpty)
        #expect(store.reminder(id: spec.id)?.categoryID == nil)
    }

    @Test func deletingACategoryKeepsItsTimers() throws {
        let category = CategorySpec(name: "Work", colorHex: "#007AFF", symbolName: "briefcase.fill")
        store.save(category)
        let timer = TimerItem(spec: TimerSpec(title: "Focus", kind: .countdown(duration: 1_500), categoryID: category.id))
        container.mainContext.insert(timer)
        try container.mainContext.save()
        store.deleteCategory(id: category.id)
        let fetched = try #require(try container.mainContext.fetch(FetchDescriptor<TimerItem>()).first)
        #expect(fetched.spec.title == "Focus")
        #expect(fetched.spec.categoryID == nil)
    }

    @Test func categoriesKeepTheirOrder() {
        for (index, name) in ["A", "B", "C"].enumerated() {
            store.save(CategorySpec(name: name, colorHex: "#007AFF", symbolName: "tag.fill", sortOrder: index))
        }
        store.moveCategories(from: IndexSet(integer: 2), to: 0)
        #expect(store.categories().map(\.name) == ["C", "A", "B"])
    }

    @Test func everyChangeTellsTheScheduler() {
        var count = 0
        store.onChange = { count += 1 }
        let spec = ReminderSpec(title: "Tea")
        store.save(spec)
        store.markDone(id: spec.id)
        store.reopen(id: spec.id)
        store.delete(id: spec.id)
        store.save(CategorySpec(name: "Work", colorHex: "#007AFF", symbolName: "tag.fill"))
        #expect(count == 5)
    }

    @Test func timersKeepTheirRunState() throws {
        let item = TimerItem(spec: TimerSpec(title: "Eggs", kind: .countdown(duration: 300)))
        item.run = TimerRunState().started(at: .now)
        container.mainContext.insert(item)
        try container.mainContext.save()
        let fetched = try #require(try container.mainContext.fetch(FetchDescriptor<TimerItem>()).first)
        #expect(fetched.spec.title == "Eggs")
        #expect(fetched.run.isRunning)
    }
}

@MainActor
struct SharedFileTests {
    let container: ModelContainer
    let store: ReminderStore

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        store = ReminderStore(context: container.mainContext)
    }

    private let original = ReminderSpec(
        title: "Tea", notes: "- [ ] Milk", categoryID: UUID(), trigger: .time(TimeTrigger(start: LocalDateTime(year: 2030, month: 1, day: 2, hour: 9), recurrence: .daily)))

    @Test func aFileRoundTripsWithoutItsCategory() throws {
        let data = try ReminderShareItem(spec: original, categoryName: "Home").fileData
        let envelope = try BackupCodec.decode(data)
        #expect(envelope.kind == .share)
        #expect(envelope.reminders.first?.title == "Tea")
        #expect(envelope.reminders.first?.trigger == original.trigger)
        #expect(envelope.reminders.first?.categoryID == nil)
    }

    @Test func theTextSaysWhatItIs() {
        let text = ReminderShareItem(spec: original, categoryName: "Home").text
        #expect(text.contains("Tea"))
        #expect(text.contains("Category: Home"))
        #expect(text.contains("☐ Milk"))
    }

    @Test func openingAFileAddsANewCopyEachTime() throws {
        let envelope = try BackupCodec.decode(try ReminderShareItem(spec: original, categoryName: nil).fileData)
        store.addShared(envelope)
        store.addShared(envelope)
        let added = store.reminders()
        #expect(added.count == 2)
        #expect(Set(added.map(\.id)).count == 2)
        #expect(!added.contains { $0.id == original.id })
    }

    @Test func aFinishedReminderArrivesOpen() throws {
        var finished = original
        finished.isCompleted = true
        finished.completedAt = .now
        let envelope = try BackupCodec.decode(try ReminderShareItem(spec: finished, categoryName: nil).fileData)
        #expect(store.addShared(envelope).first?.isCompleted == false)
    }
}

struct SoundCatalogTests {
    @Test func everySoundInTheCatalogIsInTheBundle() {
        let catalog = SoundCatalog.shared
        #expect(catalog.sounds.count == 175)
        for sound in catalog.sounds {
            #expect(Bundle.main.url(forResource: sound.file, withExtension: nil) != nil, "\(sound.file)")
            if let alarm = sound.alarmFile {
                #expect(Bundle.main.url(forResource: alarm, withExtension: nil) != nil, "\(alarm)")
            }
        }
    }

    /// Apple allows IMA4, but the Simulator's sound player stops it after about 50 ms.
    @Test func everySoundIsUncompressed() throws {
        for sound in SoundCatalog.shared.sounds {
            for file in [sound.file, sound.alarmFile].compactMap(\.self) {
                let url = try #require(Bundle.main.url(forResource: file, withExtension: nil))
                let format = try AVAudioFile(forReading: url).fileFormat
                #expect(format.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM, "\(file)")
            }
        }
    }

    @Test func namesFallBackToNudgesDefault() {
        #expect(SoundCatalog.shared.name(id: SoundID.appDefault) == "Nudge Default")
        #expect(SoundCatalog.shared.name(id: SoundID.system) == "iOS Default")
        #expect(SoundCatalog.shared.name(id: "bell-classic") == "Classic Bell")
        #expect(SoundCatalog.shared.name(id: "no-such-sound") == "Nudge Default")
    }

    @Test func theDefaultIsOneOfOurOwnSounds() {
        let catalog = SoundCatalog.shared
        #expect(catalog.sound(id: SoundID.appDefault)?.id == "bell-classic")
        #expect(catalog.sound(id: "no-such-sound")?.id == "bell-classic")
        #expect(catalog.sound(id: SoundID.system) == nil)
    }
}

@MainActor
struct AppSettingsTests {
    private func settings() throws -> AppSettings {
        let suite = "test.\(UUID().uuidString)"
        return AppSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    @Test func aNewReminderTakesTheDefaults() throws {
        let settings = try settings()
        settings.defaultAlertStyle = .alarm
        settings.defaultSnoozeMinutes = 25
        settings.defaultSoundID = "bell-classic"
        let start = LocalDateTime(year: 2030, month: 1, day: 2, hour: 9)
        let spec = settings.newReminder(title: "Tea", start: start)
        #expect(spec.alertStyle == .alarm)
        #expect(spec.snoozeMinutes == 25)
        #expect(spec.soundID == "bell-classic")
        #expect(spec.trigger == .time(TimeTrigger(start: start)))
    }

    @Test func settingsPersist() throws {
        let suite = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        AppSettings(defaults: suite).morningHour = 7
        #expect(AppSettings(defaults: suite).morningHour == 7)
    }

    @Test func theRemindersFilterStaysUntilItsReset() throws {
        let suite = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        #expect(AppSettings(defaults: suite).reminderListShow == .all)
        let category = UUID()
        let settings = AppSettings(defaults: suite)
        settings.reminderListShow = .done
        settings.reminderCategoryFilter = category
        let relaunched = AppSettings(defaults: suite)
        #expect(relaunched.reminderListShow == .done)
        #expect(relaunched.reminderCategoryFilter == category)
        relaunched.reminderCategoryFilter = nil
        #expect(AppSettings(defaults: suite).reminderCategoryFilter == nil)
    }

    @Test func quickTimersStartAsTheDefaultsAndKeepChanges() throws {
        let suite = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        let settings = AppSettings(defaults: suite)
        #expect(settings.quickTimers == QuickTimerPreset.defaults)
        settings.quickTimers.removeFirst()
        settings.quickTimers.append(QuickTimerPreset(name: "Bread", duration: 30))
        #expect(AppSettings(defaults: suite).quickTimers == settings.quickTimers)
        settings.quickTimers = []
        #expect(AppSettings(defaults: suite).quickTimers.isEmpty)
    }
}
