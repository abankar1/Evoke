import Foundation
import ReminderCore
import SwiftData
import Testing
@testable import Nudge

@MainActor
private final class Clock {
    var date: Date
    init(_ date: Date) { self.date = date }
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
struct BackupServiceTests {
    let container: ModelContainer
    let store: ReminderStore
    let timers: TimerController
    let settings: AppSettings
    let directory: URL
    private let clock: Clock
    let backups: BackupService

    init() throws {
        container = try AppDatabase.makeContainer(inMemory: true)
        store = ReminderStore(context: container.mainContext)
        let alarms = FakeAlarms()
        alarms.access = .denied
        timers = TimerController(context: container.mainContext, alarms: alarms, activities: FakeActivities())
        settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)")))
        directory = FileManager.default.temporaryDirectory.appending(path: "backups-\(UUID().uuidString)")
        let clock = Clock(LocalDateTime(year: 2030, month: 6, day: 10, hour: 9).date(in: Calendar.reminders()))
        self.clock = clock
        backups = BackupService(store: store, timers: timers, settings: settings, directory: directory, now: { clock.date })
    }

    private func fill() {
        let category = CategorySpec(name: "Home", colorHex: "#007AFF", symbolName: "house.fill")
        store.save(category)
        let start = LocalDateTime(year: 2030, month: 6, day: 1, hour: 9)
        let reminder = ReminderSpec(title: "Bins", notes: "- [x] Black", categoryID: category.id, trigger: .time(TimeTrigger(start: start, recurrence: .daily)))
        store.save(reminder)
        store.markDone(id: reminder.id, now: clock.date)
        timers.save(TimerSpec(title: "Eggs", kind: .countdown(duration: 300)))
    }

    @Test func aBackupHoldsEverything() throws {
        fill()
        let envelope = try BackupCodec.decode(try Data(contentsOf: try backups.backUpNow()))
        #expect(envelope.kind == .backup)
        #expect(envelope.categories.map(\.name) == ["Home"])
        #expect(envelope.reminders.map(\.title) == ["Bins"])
        #expect(envelope.timers.map(\.title) == ["Eggs"])
        #expect(envelope.occurrenceStates.count == 1)
    }

    @Test func aQuickTimerIsntBackedUp() async throws {
        await timers.startQuick(duration: 60, message: "")
        #expect(backups.makeEnvelope().timers.isEmpty)
    }

    @Test func deletingEverythingAndRestoringBringsItAllBack() throws {
        fill()
        let reminders = store.reminders()
        let states = store.occurrenceStates()
        let file = try backups.backUpNow()

        store.replaceAll(with: BackupEnvelope(exportedAt: clock.date))
        timers.replaceAll(with: [])
        #expect(store.reminders().isEmpty)
        #expect(timers.savedTimers().isEmpty)

        try backups.restore(from: file)
        // Backups store dates to the second, so compare what they keep.
        #expect(store.reminders().map(\.id) == reminders.map(\.id))
        #expect(store.reminders().map(\.trigger) == reminders.map(\.trigger))
        #expect(store.reminders().map(\.notes) == reminders.map(\.notes))
        #expect(store.occurrenceStates().map(\.occurrence) == states.map(\.occurrence))
        #expect(store.categories().map(\.name) == ["Home"])
        #expect(timers.savedTimers().map(\.title) == ["Eggs"])
    }

    @Test func restoringReplacesRatherThanAdds() throws {
        fill()
        let file = try backups.backUpNow()
        store.save(ReminderSpec(title: "Added later"))
        try backups.restore(from: file)
        #expect(store.reminders().map(\.title) == ["Bins"])
    }

    @Test func restoringSavesWhatsThereFirst() throws {
        fill()
        let file = try backups.backUpNow()
        store.save(ReminderSpec(title: "Added later"))
        clock.advance(120)
        try backups.restore(from: file)
        let safetyNet = try BackupCodec.decode(try Data(contentsOf: try #require(backups.backups.first)))
        #expect(safetyNet.reminders.map(\.title).contains("Added later"))
    }

    @Test func twoBackupsInTheSameMinuteAreBothKept() throws {
        fill()
        let first = try backups.backUpNow()
        let second = try backups.backUpNow()
        #expect(first != second)
        #expect(backups.backups.map(\.lastPathComponent) == [second, first].map(\.lastPathComponent))
    }

    /// Once pruning has removed the minute's first, plain-named backup, the next one mustn't take that name back, or
    /// it would sort as the oldest and be the next to go.
    @Test func theNewestBackupStaysNewestAfterPruningInTheSameMinute() throws {
        fill()
        var newest: URL?
        for _ in 0..<(BackupService.keptBackups + 2) {
            newest = try backups.backUpNow()
        }
        let expected = BackupCodec.suggestedFileName(
            for: clock.date, calendar: store.calendar, copy: BackupService.keptBackups + 2)
        #expect(newest?.lastPathComponent == expected)
        #expect(backups.backups.first?.lastPathComponent == expected)
        #expect(backups.backups.count == BackupService.keptBackups)
        let plain = BackupCodec.suggestedFileName(for: clock.date, calendar: store.calendar)
        #expect(!backups.backups.map(\.lastPathComponent).contains(plain))
    }

    @Test func restoringTwiceInAMinuteKeepsWhatWasThereBeforeTheFirst() throws {
        fill()
        let file = try backups.backUpNow()
        store.save(ReminderSpec(title: "Added later"))
        try backups.restore(from: file)
        try backups.restore(from: file)
        let saved = try backups.backups.map { try BackupCodec.decode(try Data(contentsOf: $0)) }
        #expect(saved.contains { $0.reminders.map(\.title).contains("Added later") })
    }

    @Test func theChosenFolderKeepsBothCopiesFromTheSameMinute() throws {
        fill()
        let folder = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        backups.chooseFolder(folder)
        try backups.backUpNow()
        try backups.backUpNow()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 2)
    }

    @Test func nothingIsReplacedWhenTheSafetyNetCantBeSaved() throws {
        fill()
        // A file where the backups folder should be, so the safety-net backup can't be written.
        let blocked = FileManager.default.temporaryDirectory.appending(path: "blocked-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocked)
        let clock = clock
        let stuck = BackupService(store: store, timers: timers, settings: settings, directory: blocked, now: { clock.date })
        #expect(throws: (any Error).self) { try stuck.replaceEverything(with: BackupEnvelope(exportedAt: clock.date)) }
        #expect(!stuck.restore(BackupEnvelope(exportedAt: clock.date)))
        #expect(store.reminders().map(\.title) == ["Bins"])
        #expect(timers.savedTimers().map(\.title) == ["Eggs"])
    }

    @Test func onlyTheLastSevenAreKept() throws {
        fill()
        for _ in 0..<10 {
            clock.advance(3_600)
            try backups.backUpNow()
        }
        #expect(BackupService.keptBackups == 7)
        #expect(backups.backups.count == 7)
        let newest = BackupCodec.suggestedFileName(for: clock.date, calendar: store.calendar)
        #expect(backups.backups.first?.lastPathComponent == newest)
    }

    @Test func anAutomaticBackupWaitsADay() throws {
        fill()
        backups.backUpIfDue()
        #expect(backups.backups.count == 1)
        clock.advance(3_600)
        backups.backUpIfDue()
        #expect(backups.backups.count == 1)
        clock.advance(BackupService.dailyInterval)
        backups.backUpIfDue()
        #expect(backups.backups.count == 2)
    }

    @Test func nothingToKeepMeansNoBackup() {
        backups.backUpIfDue()
        #expect(backups.backups.isEmpty)
    }

    @Test func automaticBackupsCanBeTurnedOff() {
        fill()
        settings.autoBackupEnabled = false
        backups.backUpIfDue()
        #expect(backups.backups.isEmpty)
    }

    @Test func aChosenFolderGetsACopy() throws {
        fill()
        let folder = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        backups.chooseFolder(folder)
        #expect(backups.chosenFolderName == folder.lastPathComponent)
        try backups.backUpNow()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).count == 1)
        #expect(backups.folderProblem == nil)
    }

    @Test func theChosenFolderAlsoKeepsSevenAndNothingElseGoes() throws {
        fill()
        let folder = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let theirs = ["Tax return.pdf", "Old notes.nudgebackup"]
        for name in theirs { try Data("x".utf8).write(to: folder.appending(path: name)) }
        backups.chooseFolder(folder)
        for _ in 0..<10 {
            clock.advance(3_600)
            try backups.backUpNow()
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path())
        #expect(names.filter { $0.hasPrefix("Nudge Backup ") }.count == 7)
        #expect(Set(theirs).isSubset(of: names))
    }

    @Test func aMissingFolderIsReportedAndTheBackupStillHappens() throws {
        fill()
        let folder = FileManager.default.temporaryDirectory.appending(path: "gone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        backups.chooseFolder(folder)
        try FileManager.default.removeItem(at: folder)
        try backups.backUpNow()
        #expect(backups.backups.count == 1)
        #expect(backups.folderProblem != nil)
    }

    @Test func aSharedReminderIsntTakenForABackup() throws {
        fill()
        let file = directory.appending(path: "shared.nudgebackup")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ReminderShareItem(spec: ReminderSpec(title: "Tea"), categoryName: nil).fileData.write(to: file)
        #expect(throws: BackupCodec.Failure.notABackup) { try backups.restore(from: file) }
        #expect(store.reminders().map(\.title) == ["Bins"])
    }

    @Test func aDamagedFileIsRefusedAndNothingChanges() throws {
        fill()
        let bad = directory.appending(path: "bad.nudgebackup")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not a backup".utf8).write(to: bad)
        #expect(throws: BackupCodec.Failure.notABackup) { try backups.restore(from: bad) }
        #expect(store.reminders().count == 1)
    }

    @Test func runningTimersStopForARestore() async throws {
        let spec = TimerSpec(title: "Eggs", kind: .countdown(duration: 300), alertStyle: .notification)
        timers.save(spec)
        await timers.start(id: spec.id)
        try backups.replaceEverything(with: BackupEnvelope(exportedAt: clock.date, timers: [spec]))
        #expect(timers.notificationEntries().isEmpty)
        #expect(timers.savedTimers().map(\.id) == [spec.id])
    }
}

struct HelpTests {
    @Test func everyArticleHasSomethingToSay() {
        #expect(!HelpArticle.all.isEmpty)
        #expect(Set(HelpArticle.all.map(\.id)).count == HelpArticle.all.count)
        for article in HelpArticle.all {
            #expect(!article.sections.isEmpty, "\(article.title)")
            #expect(Set(article.sections.map(\.0)).count == article.sections.count, "\(article.title)")
        }
    }
}
