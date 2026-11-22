import ActivityKit
import AppIntents
import ReminderCore
import SwiftUI
import WidgetKit

/// Count-ups, queues, and countdowns that arrive as notifications.
struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivityAttributes.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    TimerTitle(attributes: context.attributes, state: context.state)
                    TimerControls(attributes: context.attributes, state: context.state, isOver: context.isStale)
                }
                Spacer()
                TimerClock(clock: context.state.clock, isOver: context.isStale)
                    .font(.system(size: 40, weight: .medium, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: 150, alignment: .trailing)
            }
            .padding()
        } dynamicIsland: { context in
            let attributes = context.attributes
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimerTitle(attributes: attributes, state: state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimerClock(clock: state.clock, isOver: context.isStale)
                        .font(.title2.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TimerControls(attributes: attributes, state: state, isOver: context.isStale)
                }
            } compactLeading: {
                Image(systemName: attributes.symbolName)
                    .foregroundStyle(Theme.Palette.timer)
            } compactTrailing: {
                TimerClock(clock: state.clock, isOver: false)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: attributes.symbolName)
                    .foregroundStyle(Theme.Palette.timer)
            }
            .keylineTint(Theme.Palette.timer)
        }
    }
}

private struct TimerTitle: View {
    let attributes: TimerActivityAttributes
    let state: TimerActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(attributes.title)
                    .lineLimit(1)
            } icon: {
                Image(systemName: attributes.symbolName)
                    .foregroundStyle(Theme.Palette.timer)
            }
            .font(.headline)
            if let detail = state.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// The system keeps these ticking without waking the extension.
private struct TimerClock: View {
    let clock: TimerActivityAttributes.ContentState.Clock
    /// Past its end, with the app probably asleep and unable to say so.
    let isOver: Bool

    var body: some View {
        if isOver {
            Text("Time's up")
        } else {
            running
        }
    }

    @ViewBuilder private var running: some View {
        switch clock {
        case .countingDown(let start, let end):
            // A closed range traps when reversed, and a crash here would just blank the activity.
            Text(timerInterval: start...max(start, end), countsDown: true)
                .multilineTextAlignment(.trailing)
        case .countingUp(let from):
            Text(from, style: .timer)
                .multilineTextAlignment(.trailing)
        case .paused(let seconds):
            Text(verbatim: TimerMath.clock(seconds))
        }
    }
}

private struct TimerControls: View {
    let attributes: TimerActivityAttributes
    let state: TimerActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        // Once it has run out there's nothing left to stop. The card goes when the app next runs, or when it's
        // swiped away.
        if !isOver {
            HStack {
                if case .paused = state.clock {
                    Button(intent: TimerControlIntent(timerID: attributes.timerID, action: .resume)) {
                        Label("Resume", systemImage: "play.fill")
                    }
                } else {
                    Button(intent: TimerControlIntent(timerID: attributes.timerID, action: .pause)) {
                        Label("Pause", systemImage: "pause.fill")
                    }
                }
                Button(intent: TimerControlIntent(timerID: attributes.timerID, action: .stop)) {
                    Label("Stop", systemImage: "stop.fill")
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            .fixedSize()
            .tint(Theme.Palette.timer)
        }
    }
}
