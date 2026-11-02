import CoreTransferable
import Foundation
import ReminderCore
import UniformTypeIdentifiers

extension UTType {
    static let sharedReminder = UTType(exportedAs: "com.akshaybankar.nudge.item")
    static let reminderBackup = UTType(exportedAs: "com.akshaybankar.nudge.backup")
}

/// A reminder on its way to someone else: as text for Mail, Messages and printing, and as a file that another copy of
/// the app can add. Its history stays behind.
struct ReminderShareItem: Transferable {
    let spec: ReminderSpec
    let text: String

    init(spec: ReminderSpec, categoryName: String?) {
        self.spec = spec
        text = ShareFormatter.text(for: spec, categoryName: categoryName, calendar: Calendar.reminders(), locale: .current)
    }

    var fileData: Data {
        get throws {
            var shared = spec
            shared.categoryID = nil
            return try BackupCodec.encode(BackupEnvelope(kind: .share, exportedAt: .now, reminders: [shared]))
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .sharedReminder) { try $0.fileData }
            .suggestedFileName { "\($0.spec.title.isEmpty ? "Reminder" : $0.spec.title).\(BackupCodec.shareExtension)" }
        ProxyRepresentation(exporting: \.text)
    }
}

extension ReminderStore {
    /// Adds reminders from a shared file as new ones, even if it's been opened before.
    @discardableResult
    func addShared(_ envelope: BackupEnvelope) -> [ReminderSpec] {
        envelope.reminders.map { original in
            var copy = original
            copy.id = UUID()
            copy.categoryID = nil
            copy.isCompleted = false
            copy.completedAt = nil
            copy.createdAt = .now
            save(copy)
            return copy
        }
    }
}
