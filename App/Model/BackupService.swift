import Foundation
import Observation
import ReminderCore

/// Backups are versioned JSON files in Documents/Backups, which also shows up in the Files app. With no iCloud sync,
/// they're how data leaves the phone, so a copy can also go to a folder the user picks, such as one in iCloud Drive.
@MainActor @Observable
final class BackupService {
    static let keptBackups = 7
    static let dailyInterval: TimeInterval = 86_400

    private(set) var backups: [URL] = []
    /// What went wrong with the chosen folder last time, if anything.
    private(set) var folderProblem: String?

    @ObservationIgnored private let store: ReminderStore
    @ObservationIgnored private let timers: TimerController
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let now: () -> Date

    init(
        store: ReminderStore, timers: TimerController, settings: AppSettings,
        directory: URL = .documentsDirectory.appending(path: "Backups"), now: @escaping () -> Date = { .now }
    ) {
        self.store = store
        self.timers = timers
        self.settings = settings
        self.directory = directory
        self.now = now
        refreshList()
    }

    func refreshList() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        backups = files.filter { $0.pathExtension == BackupCodec.backupExtension }
            .sorted { BackupCodec.isNewer($0.lastPathComponent, than: $1.lastPathComponent) }
    }

    func makeEnvelope() -> BackupEnvelope {
        BackupEnvelope(
            kind: .backup, exportedAt: now(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            categories: store.categories(), reminders: store.reminders(), timers: timers.savedTimers(),
            occurrenceStates: store.occurrenceStates())
    }

    @discardableResult
    func backUpNow() throws -> URL {
        let data = try BackupCodec.encode(makeEnvelope())
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: unusedName(in: directory))
        try data.write(to: file, options: .atomic)
        settings.lastBackupDate = now()
        pruneOldBackups()
        refreshList()
        copyToChosenFolder(data)
        return file
    }

    /// Run at launch. Nothing happens unless a day has gone by and there's something to keep.
    func backUpIfDue() {
        guard settings.autoBackupEnabled, !store.reminders().isEmpty || !timers.savedTimers().isEmpty else { return }
        if let last = settings.lastBackupDate, now().timeIntervalSince(last) < Self.dailyInterval { return }
        _ = try? backUpNow()
    }

    /// Replaces everything with what's in the backup. The current data is saved first, so this can be undone, and if
    /// that save fails nothing is replaced and the error is thrown.
    func replaceEverything(with envelope: BackupEnvelope) throws {
        try backUpNow()
        timers.replaceAll(with: envelope.timers)
        store.replaceAll(with: envelope)
    }

    /// The same, for callers with nowhere to show the error. False means nothing was replaced.
    @discardableResult
    func restore(_ envelope: BackupEnvelope) -> Bool {
        do {
            try replaceEverything(with: envelope)
            return true
        } catch {
            return false
        }
    }

    func restore(from url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let envelope = try BackupCodec.decode(try Data(contentsOf: url))
        // A shared reminder is the same format, and restoring one would wipe everything else.
        guard envelope.kind == .backup else { throw BackupCodec.Failure.notABackup }
        try replaceEverything(with: envelope)
    }

    func chooseFolder(_ url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        settings.backupFolderBookmark = try? url.bookmarkData()
        folderProblem = nil
    }

    func forgetFolder() {
        settings.backupFolderBookmark = nil
        folderProblem = nil
    }

    var chosenFolderName: String? {
        guard let bookmark = settings.backupFolderBookmark else { return nil }
        var isStale = false
        return (try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale))?.lastPathComponent
    }

    private func pruneOldBackups() {
        refreshList()
        for old in backups.dropFirst(Self.keptBackups) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// The chosen folder is the user's, so only files named as Nudge names its backups ever go from it.
    private func pruneOldCopies(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let copies = files.filter {
            $0.pathExtension == BackupCodec.backupExtension && $0.lastPathComponent.hasPrefix("Nudge Backup ")
        }
        let newestFirst = copies.sorted { BackupCodec.isNewer($0.lastPathComponent, than: $1.lastPathComponent) }
        for old in newestFirst.dropFirst(Self.keptBackups) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// The name for a backup made now, numbered if one from this minute is already in `folder`. Writing replaces a
    /// file of the same name, and two restores in a minute would otherwise lose the data saved before the first.
    /// The number is one past the highest already there, not the first one free: once pruning has removed the
    /// minute's oldest copy, reusing its name would make the newest backup sort as the oldest and be pruned next.
    private func unusedName(in folder: URL) -> String {
        let plain = BackupCodec.suggestedFileName(for: now(), calendar: store.calendar)
        let stem = (plain as NSString).deletingPathExtension
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let copies = names.filter { ($0 as NSString).pathExtension == BackupCodec.backupExtension }.compactMap { name -> Int? in
            let other = (name as NSString).deletingPathExtension
            if other == stem { return 1 }
            guard other.hasPrefix(stem + " ") else { return nil }
            return Int(other.dropFirst(stem.count + 1))
        }
        guard let highest = copies.max() else { return plain }
        return BackupCodec.suggestedFileName(for: now(), calendar: store.calendar, copy: highest + 1)
    }

    private func copyToChosenFolder(_ data: Data) {
        guard let bookmark = settings.backupFolderBookmark else { return }
        var isStale = false
        do {
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
            let isScoped = folder.startAccessingSecurityScopedResource()
            defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
            try data.write(to: folder.appending(path: unusedName(in: folder)), options: .atomic)
            pruneOldCopies(in: folder)
            if isStale { settings.backupFolderBookmark = try? folder.bookmarkData() }
            folderProblem = nil
        } catch {
            folderProblem = "Couldn't save to the chosen folder. Choose it again."
        }
    }
}
