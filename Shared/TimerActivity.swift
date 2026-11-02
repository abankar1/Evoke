import ActivityKit
import AppIntents
import Foundation

/// The Live Activity for timers AlarmKit isn't counting down itself: count-ups, queues, and countdowns that arrive as
/// notifications. Live Activity payloads are capped at 4 KB, so this holds a short title and no notes.
struct TimerActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Clock: Codable, Hashable, Sendable {
            case countingDown(start: Date, end: Date)
            case countingUp(from: Date)
            case paused(seconds: TimeInterval)
        }

        var clock: Clock
        var detail: String?

        /// When the timer runs out. Nothing wakes the app then, so this is how the Lock Screen finds out.
        var endDate: Date? {
            if case .countingDown(_, let end) = clock { return end }
            return nil
        }
    }

    var timerID: UUID
    var title: String
    var symbolName: String
}

enum TimerControlAction: String, Sendable {
    case pause, resume, stop

    /// Set by the app. The widget only draws the buttons, and their intent runs in the app's process.
    @MainActor static var handler: ((UUID, TimerControlAction) async -> Void)?
}

/// A timer's buttons on the Lock Screen and on a ringing queue alarm.
struct TimerControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Control Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timerID: String
    @Parameter(title: "Action") var action: String

    init() {}

    init(timerID: UUID, action: TimerControlAction) {
        self.timerID = timerID.uuidString
        self.action = action.rawValue
    }

    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timerID), let action = TimerControlAction(rawValue: action) {
            await TimerControlAction.handler?(id, action)
        }
        return .result()
    }
}
