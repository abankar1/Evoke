import ActivityKit
import AlarmKit
import AppIntents
import EvokeCore
import SwiftUI
import WidgetKit

/// What an alarm shows while it counts down or is paused. iOS draws the ringing screen itself.
@available(iOS 26.0, *)
struct AlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<ReminderAlarmMetadata>.self) { context in
            AlarmLockScreenView(attributes: context.attributes, state: context.state)
                .padding()
        } dynamicIsland: { context in
            let attributes = context.attributes
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AlarmTitle(attributes: attributes, mode: state.mode)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AlarmClock(mode: state.mode)
                        .font(.title2.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    AlarmControls(attributes: attributes, state: state)
                }
            } compactLeading: {
                AlarmSymbol(attributes: attributes)
            } compactTrailing: {
                AlarmClock(mode: state.mode)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                AlarmSymbol(attributes: attributes)
            }
            .keylineTint(attributes.tintColor)
        }
    }
}

@available(iOS 26.0, *)
private struct AlarmLockScreenView: View {
    let attributes: AlarmAttributes<ReminderAlarmMetadata>
    let state: AlarmPresentationState

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                AlarmTitle(attributes: attributes, mode: state.mode)
                AlarmControls(attributes: attributes, state: state)
            }
            Spacer()
            // Timer text takes all the width it's offered, which would squeeze the buttons.
            AlarmClock(mode: state.mode)
                .font(.system(size: 40, weight: .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: 150, alignment: .trailing)
        }
    }
}

@available(iOS 26.0, *)
private struct AlarmSymbol: View {
    let attributes: AlarmAttributes<ReminderAlarmMetadata>

    var body: some View {
        Image(systemName: attributes.metadata?.kind.symbolName ?? "bell.fill")
            .foregroundStyle(attributes.tintColor)
    }
}

@available(iOS 26.0, *)
private struct AlarmTitle: View {
    let attributes: AlarmAttributes<ReminderAlarmMetadata>
    let mode: AlarmPresentationState.Mode

    var body: some View {
        Label {
            Text(title)
                .lineLimit(1)
        } icon: {
            AlarmSymbol(attributes: attributes)
        }
        .font(.headline)
    }

    private var title: LocalizedStringResource {
        let presentation = attributes.presentation
        return switch mode {
        case .countdown: presentation.countdown?.title ?? presentation.alert.title
        case .paused: presentation.paused?.title ?? presentation.alert.title
        default: presentation.alert.title
        }
    }
}

/// The time left. The system keeps a timer interval ticking without waking the extension.
@available(iOS 26.0, *)
private struct AlarmClock: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        switch mode {
        case .countdown(let countdown):
            // A closed range traps when reversed, and a crash here would just blank the activity.
            Text(timerInterval: countdown.startDate...max(countdown.startDate, countdown.fireDate), countsDown: true)
                .multilineTextAlignment(.trailing)
        case .paused(let paused):
            Text(verbatim: TimerMath.clock(max(0, paused.totalCountdownDuration - paused.previouslyElapsedDuration)))
        default:
            EmptyView()
        }
    }
}

@available(iOS 26.0, *)
private struct AlarmControls: View {
    let attributes: AlarmAttributes<ReminderAlarmMetadata>
    let state: AlarmPresentationState

    var body: some View {
        // Only a clock that's still going has anything to stop: a ringing alarm gets iOS's own Stop.
        switch state.mode {
        case .countdown, .paused:
            HStack {
                pauseOrResume
                if let timerID {
                    Button(intent: TimerControlIntent(timerID: timerID, action: .stop)) {
                        Label("Stop", systemImage: "stop.fill")
                    }
                } else {
                    Button(intent: StopAlarmIntent(alarmID: state.alarmID)) {
                        Label("Stop", systemImage: "stop.fill")
                    }
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            .fixedSize()
            .tint(attributes.tintColor)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var pauseOrResume: some View {
        switch state.mode {
        case .countdown:
            if let pause = attributes.presentation.countdown?.pauseButton {
                if let timerID {
                    Button(intent: TimerControlIntent(timerID: timerID, action: .pause)) {
                        ControlLabel(button: pause)
                    }
                } else {
                    Button(intent: PauseAlarmIntent(alarmID: state.alarmID)) {
                        ControlLabel(button: pause)
                    }
                }
            }
        case .paused:
            if let resume = attributes.presentation.paused?.resumeButton {
                if let timerID {
                    Button(intent: TimerControlIntent(timerID: timerID, action: .resume)) {
                        ControlLabel(button: resume)
                    }
                } else {
                    Button(intent: ResumeAlarmIntent(alarmID: state.alarmID)) {
                        ControlLabel(button: resume)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    /// A timer's buttons go through the app, so its own record of the timer stays right.
    private var timerID: UUID? {
        attributes.metadata?.kind == .timer ? attributes.metadata?.ownerID : nil
    }
}

@available(iOS 26.0, *)
private struct ControlLabel: View {
    let button: AlarmButton

    var body: some View {
        Label {
            Text(button.text)
        } icon: {
            Image(systemName: button.systemImageName)
        }
    }
}
