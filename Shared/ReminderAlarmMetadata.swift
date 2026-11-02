import AlarmKit
import Foundation

/// Travels with an alarm so its Live Activity knows what it belongs to. Live Activity payloads
/// are capped at 4 KB, so this holds ids only; titles live in the alarm's presentation.
struct ReminderAlarmMetadata: AlarmMetadata {
    enum Kind: String, Codable, Sendable {
        case reminder, timer, queueStep, lab

        var symbolName: String {
            switch self {
            case .reminder: "bell.fill"
            case .timer: "timer"
            case .queueStep: "list.number"
            case .lab: "testtube.2"
            }
        }
    }

    var kind: Kind
    var ownerID: UUID?
}
