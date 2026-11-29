import AlarmKit
import Foundation

/// Travels with an alarm so its Live Activity knows what it belongs to. Live Activity payloads
/// are capped at 4 KB, so this holds ids only; titles live in the alarm's presentation.
struct ReminderAlarmMetadata: Codable, Hashable, Sendable {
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


// AlarmKit arrived in iOS 26. Before that this only travels inside the app.
@available(iOS 26.0, *)
extension ReminderAlarmMetadata: AlarmMetadata {}
