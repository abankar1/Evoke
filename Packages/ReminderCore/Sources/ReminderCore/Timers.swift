import Foundation

public struct TimerStep: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var label: String
    public var duration: TimeInterval
    /// Overrides the timer's sound at the end of this step.
    public var soundID: String?

    public init(id: UUID = UUID(), label: String = "", duration: TimeInterval, soundID: String? = nil) {
        self.id = id
        self.label = label
        self.duration = duration
        self.soundID = soundID
    }
}

public enum TimerKind: Hashable, Codable, Sendable {
    case countdown(duration: TimeInterval)
    /// Counts up from zero; alerts once at `target`, if set.
    case countUp(target: TimeInterval?)
    /// Countdowns that run back to back, alerting at the end of each step.
    case queue(steps: [TimerStep])
}

public struct TimerSpec: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    /// Shown when the timer goes off.
    public var message: String
    public var kind: TimerKind
    public var soundID: String
    public var alertStyle: AlertStyle
    public var categoryID: UUID?
    public var createdAt: Date

    public init(
        id: UUID = UUID(), title: String, message: String = "", kind: TimerKind,
        soundID: String = SoundID.appDefault, alertStyle: AlertStyle = .alarm,
        categoryID: UUID? = nil, createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.kind = kind
        self.soundID = soundID
        self.alertStyle = alertStyle
        self.categoryID = categoryID
        self.createdAt = createdAt
    }
}

/// A button under Quick Timer that starts a countdown in one tap. People can change, add and remove them.
public struct QuickTimerPreset: Hashable, Codable, Sendable, Identifiable {
    /// The most there can be.
    public static let limit = 7

    /// What a new install starts with. Their ids are fixed, so they're the same until someone changes them.
    public static let defaults: [QuickTimerPreset] = [
        ("Tea", 180), ("Eggs", 360), ("Pasta", 600), ("Pizza", 720), ("Nap", 1_200), ("Laundry", 2_700),
    ].map { QuickTimerPreset(id: StableID.uuid("quick-timer.\($0.0)"), name: $0.0, duration: $0.1) }

    public var id: UUID
    public var name: String
    public var duration: TimeInterval

    public init(id: UUID = UUID(), name: String, duration: TimeInterval) {
        self.id = id
        self.name = name
        self.duration = TimerMath.clampedDuration(duration)
    }

    /// `presets` with `preset` in place of the one that has its id, or added at the end if there's room for it.
    public static func saving(_ preset: QuickTimerPreset, in presets: [QuickTimerPreset]) -> [QuickTimerPreset] {
        var presets = presets
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else if presets.count < limit {
            presets.append(preset)
        }
        return presets
    }
}

/// Where a timer is in its run. Elapsed time is banked on pause, so `startedAt` only covers the current segment.
public struct TimerRunState: Hashable, Codable, Sendable {
    /// Bumped on every (re)start so each run's alerts get new identities.
    public var runID: Int
    /// Start of the current running segment; nil while paused or idle.
    public var startedAt: Date?
    /// Elapsed time banked by earlier segments.
    public var accumulated: TimeInterval

    public init(runID: Int = 0, startedAt: Date? = nil, accumulated: TimeInterval = 0) {
        self.runID = runID
        self.startedAt = startedAt
        self.accumulated = accumulated
    }

    public static let idle = TimerRunState()

    public var isRunning: Bool { startedAt != nil }
    public var isPaused: Bool { startedAt == nil && accumulated > 0 }

    public func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    public func started(at now: Date) -> TimerRunState {
        TimerRunState(runID: runID + 1, startedAt: now, accumulated: 0)
    }

    public func paused(at now: Date) -> TimerRunState {
        guard startedAt != nil else { return self }
        return TimerRunState(runID: runID, startedAt: nil, accumulated: elapsed(at: now))
    }

    public func resumed(at now: Date) -> TimerRunState {
        guard startedAt == nil else { return self }
        return TimerRunState(runID: runID, startedAt: now, accumulated: accumulated)
    }

    public func reset() -> TimerRunState {
        TimerRunState(runID: runID)
    }
}

public enum TimerMath {
    public static let minimumDuration: TimeInterval = 1
    /// 7 days.
    public static let maximumDuration: TimeInterval = 7 * 24 * 3_600

    /// Whole seconds between 1 second and 7 days.
    public static func clampedDuration(_ seconds: TimeInterval) -> TimeInterval {
        min(max(seconds.rounded(), minimumDuration), maximumDuration)
    }

    /// The full length of a countdown or queue; nil for count-up timers.
    public static func totalDuration(of kind: TimerKind) -> TimeInterval? {
        switch kind {
        case .countdown(let duration): duration
        case .queue(let steps): steps.reduce(TimeInterval(0)) { $0 + $1.duration }
        case .countUp: nil
        }
    }

    public static func remaining(of kind: TimerKind, run: TimerRunState, at now: Date) -> TimeInterval? {
        totalDuration(of: kind).map { max(0, $0 - run.elapsed(at: now)) }
    }

    public struct QueuePosition: Hashable, Sendable {
        public var stepIndex: Int
        public var stepElapsed: TimeInterval
        public var stepRemaining: TimeInterval
        public var isFinished: Bool
    }

    public static func queuePosition(of steps: [TimerStep], elapsed: TimeInterval) -> QueuePosition {
        var stepStart: TimeInterval = 0
        for (index, step) in steps.enumerated() {
            let stepEnd = stepStart + step.duration
            if elapsed < stepEnd {
                return QueuePosition(
                    stepIndex: index, stepElapsed: elapsed - stepStart, stepRemaining: stepEnd - elapsed,
                    isFinished: false)
            }
            stepStart = stepEnd
        }
        return QueuePosition(
            stepIndex: max(0, steps.count - 1), stepElapsed: steps.last?.duration ?? 0, stepRemaining: 0,
            isFinished: true)
    }

    public struct AlertTime: Hashable, Sendable {
        /// The queue step that ends; 0 for other timers.
        public var index: Int
        public var date: Date
    }

    /// When a running timer must alert: the end of a countdown, the end of each remaining queue step, or a
    /// count-up target. Paused and idle timers have none.
    public static func upcomingAlerts(of kind: TimerKind, run: TimerRunState, at now: Date) -> [AlertTime] {
        guard let startedAt = run.startedAt else { return [] }
        /// The instant that is `offset` seconds into the run.
        func instant(_ offset: TimeInterval) -> Date { startedAt.addingTimeInterval(offset - run.accumulated) }
        switch kind {
        case .countdown(let duration):
            let date = instant(duration)
            return date > now ? [AlertTime(index: 0, date: date)] : []
        case .countUp(let target):
            guard let target else { return [] }
            let date = instant(target)
            return date > now ? [AlertTime(index: 0, date: date)] : []
        case .queue(let steps):
            var offset: TimeInterval = 0
            var alerts: [AlertTime] = []
            for (index, step) in steps.enumerated() {
                offset += step.duration
                let date = instant(offset)
                if date > now { alerts.append(AlertTime(index: index, date: date)) }
            }
            return alerts
        }
    }

    /// "4:05" or "1:02:03".
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3_600
        let minutes = total % 3_600 / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    /// "5 sec", "1 min 30 sec" or "2 hr 5 min", for saying how long a timer ran once its clock has nothing to show.
    public static func length(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let parts = [(total / 3_600, "hr"), (total % 3_600 / 60, "min"), (total % 60, "sec")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "0 sec" : parts.joined(separator: " ")
    }

    /// "Time's up · 5 min timer", or just "Time's up" for a timer that has no set length.
    public static func timesUp(_ kind: TimerKind) -> String {
        totalDuration(of: kind).map { "Time's up · \(length($0)) timer" } ?? "Time's up"
    }
}

/// What a timer should show at a given moment.
public struct TimerDisplay: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case idle, running, paused, finished
    }

    public var phase: Phase
    /// Time left, or time so far on a count-up timer.
    public var seconds: TimeInterval
    /// How far through it is, from 0 to 1. Nil on a count-up timer with no target.
    public var progress: Double?
    /// The queue step under way, for queues that are going.
    public var stepIndex: Int?
    public var stepLabel: String?

    public init(kind: TimerKind, run: TimerRunState, at now: Date) {
        let elapsed = run.elapsed(at: now)
        let hasStarted = run.startedAt != nil || run.accumulated > 0
        let total = TimerMath.totalDuration(of: kind)

        switch kind {
        case .countdown:
            seconds = TimerMath.remaining(of: kind, run: run, at: now) ?? 0
        case .countUp:
            seconds = elapsed
        case .queue(let steps):
            let position = TimerMath.queuePosition(of: steps, elapsed: elapsed)
            seconds = hasStarted ? position.stepRemaining : total ?? 0
            if hasStarted, !position.isFinished, steps.indices.contains(position.stepIndex) {
                let step = steps[position.stepIndex]
                stepIndex = position.stepIndex
                stepLabel = step.label.isEmpty ? "Step \(position.stepIndex + 1)" : step.label
            }
        }

        if case .countUp(let target) = kind {
            progress = target.map { $0 > 0 ? min(1, elapsed / $0) : 1 }
        } else if let total {
            progress = total > 0 ? min(1, elapsed / total) : 1
        }

        if !hasStarted {
            phase = .idle
        } else if let total, elapsed >= total {
            phase = .finished
        } else {
            phase = run.isRunning ? .running : .paused
        }
    }
}
