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
        // The names start with the time, so name order is age order.
        backups = files.filter { $0.pathExtension == BackupCodec.backupExtension }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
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
        let name = BackupCodec.suggestedFileName(for: now(), calendar: store.calendar)
        let file = directory.appending(path: name)
        try data.write(to: file, options: .atomic)
        settings.lastBackupDate = now()
        pruneOldBackups()
        refreshList()
        copyToChosenFolder(data, name: name)
        return file
    }

    /// Run at launch. Nothing happens unless a day has gone by and there's something to keep.
    func backUpIfDue() {
        guard settings.autoBackupEnabled, !store.reminders().isEmpty || !timers.savedTimers().isEmpty else { return }
        if let last = settings.lastBackupDate, now().timeIntervalSince(last) < Self.dailyInterval { return }
        _ = try? backUpNow()
    }

    /// Replaces everything with what's in the backup. The current data is saved first, so this can be undone.
    func restore(_ envelope: BackupEnvelope) {
        _ = try? backUpNow()
        timers.replaceAll(with: envelope.timers)
        store.replaceAll(with: envelope)
    }

    func restore(from url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let envelope = try BackupCodec.decode(try Data(contentsOf: url))
        // A shared reminder is the same format, and restoring one would wipe everything else.
        guard envelope.kind == .backup else { throw BackupCodec.Failure.notABackup }
        restore(envelope)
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
        for old in copies.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(Self.keptBackups) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    private func copyToChosenFolder(_ data: Data, name: String) {
        guard let bookmark = settings.backupFolderBookmark else { return }
        var isStale = false
        do {
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
            let isScoped = folder.startAccessingSecurityScopedResource()
            defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
            try data.write(to: folder.appending(path: name), options: .atomic)
            pruneOldCopies(in: folder)
            if isStale { settings.backupFolderBookmark = try? folder.bookmarkData() }
            folderProblem = nil
        } catch {
            folderProblem = "Couldn't save to the chosen folder. Choose it again."
        }
    }
}
