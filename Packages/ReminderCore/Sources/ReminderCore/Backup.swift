import Foundation

/// A versioned JSON snapshot of the user's data. Backups hold everything; shared files hold a single item.
public struct BackupEnvelope: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case backup, share
    }

    public static let formatIdentifier = "com.akshaybankar.nudge"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var kind: Kind
    public var exportedAt: Date
    public var appVersion: String?
    public var categories: [CategorySpec]
    public var reminders: [ReminderSpec]
    public var timers: [TimerSpec]
    public var occurrenceStates: [OccurrenceState]

    public init(
        kind: Kind = .backup, exportedAt: Date, appVersion: String? = nil, categories: [CategorySpec] = [],
        reminders: [ReminderSpec] = [], timers: [TimerSpec] = [], occurrenceStates: [OccurrenceState] = []
    ) {
        format = Self.formatIdentifier
        version = Self.currentVersion
        self.kind = kind
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.categories = categories
        self.reminders = reminders
        self.timers = timers
        self.occurrenceStates = occurrenceStates
    }
}

public enum BackupCodec {
    public enum Failure: Error, Equatable {
        case notABackup
        /// Made by a newer version of the app.
        case unsupportedVersion(Int)
    }

    public static let backupExtension = "nudgebackup"
    public static let shareExtension = "nudge"

    /// Dates are stored to the second.
    public static func encode(_ envelope: BackupEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> BackupEnvelope {
        struct Header: Decodable {
            var format: String?
            var version: Int?
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == BackupEnvelope.formatIdentifier,
              let version = header.version
        else { throw Failure.notABackup }
        guard version <= BackupEnvelope.currentVersion else { throw Failure.unsupportedVersion(version) }
        return try decoder.decode(BackupEnvelope.self, from: data)
    }

    public static func suggestedFileName(for date: Date, calendar: Calendar) -> String {
        let time = LocalDateTime(date, calendar: calendar)
        let stamp = String(
            format: "%04d-%02d-%02d %02d%02d", time.year, time.month, time.day, time.hour, time.minute)
        return "Nudge Backup \(stamp).\(backupExtension)"
    }
}
