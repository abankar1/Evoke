#if DEBUG
import AlarmKit
import AppIntents
import UIKit

/// Runs when the system Stop button is pressed, if iOS runs it at all, which is what the Lab is
/// here to find out. Stopping needs nothing from us: iOS has already done it.
@available(iOS 26.1, *)
struct LabStopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lab Stop"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    @MainActor func perform() throws -> some IntentResult {
        LabLog.record("intent", "Stop \(LabIntentReport.describe(alarmID: alarmID))")
        return .result()
    }
}

/// A `.custom` button: iOS only runs this, so whether the ring ends is up to us.
@available(iOS 26.1, *)
struct LabDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lab Done"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    @MainActor func perform() throws -> some IntentResult {
        LabLog.record("intent", "Done \(LabIntentReport.describe(alarmID: alarmID))")
        if let id = UUID(uuidString: alarmID) {
            do {
                try AlarmManager.shared.stop(id: id)
                LabLog.record("intent", "Done stopped it, now \(LabIntentReport.describe(alarmID: alarmID))")
            } catch {
                LabLog.record("intent", "Done couldn't stop it: \(error)")
            }
        }
        return .result()
    }
}

@available(iOS 26.1, *)
@MainActor
enum LabIntentReport {
    static func describe(alarmID: String) -> String {
        let id = UUID(uuidString: alarmID)
        let state = (try? AlarmManager.shared.alarms)?.first { $0.id == id }?.state
        let stateText = state.map { "\($0)" } ?? "gone"
        let applicationState = switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        let process = "pid=\(ProcessInfo.processInfo.processIdentifier)"
        return "\(alarmID.prefix(8)) alarm=\(stateText) app=\(applicationState) \(process)"
    }
}
#endif
