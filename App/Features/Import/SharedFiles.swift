import Foundation
import ReminderCore
import UniformTypeIdentifiers

extension UTType {
    static let sharedReminder = UTType(exportedAs: "com.akshaybankar.nudge.item")
    static let reminderBackup = UTType(exportedAs: "com.akshaybankar.nudge.backup")
}

extension ReminderStore {
    /// Adds reminders from a reminder file as new ones, even if it's been opened before. Nudge no longer sends these,
    /// but it still opens one sent before then.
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
