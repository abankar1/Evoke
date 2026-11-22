import ReminderCore
import SwiftData
import SwiftUI

/// Digits big enough to read across a room. The screen stays on, and a tap anywhere pauses or resumes.
struct SuperSizeTimerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TimerController.self) private var timers
    @Query private var items: [TimerItem]

    private let timerID: UUID

    init(timerID: UUID) {
        self.timerID = timerID
        _items = Query(filter: #Predicate { $0.uuid == timerID })
    }

    var body: some View {
        ZStack {
            Theme.Palette.stage.ignoresSafeArea()
            if let item = items.first {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    content(item, display: TimerDisplay(kind: item.spec.kind, run: item.run, at: context.date))
                }
            }
        }
        .foregroundStyle(Theme.Palette.onStage)
        .overlay(alignment: .topLeading) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(Theme.Palette.onStage)
                .padding()
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: isOver) { _, isOver in
            if isOver { dismiss() }
        }
    }

    /// Stopped, or finished and cleared away. A quick timer is deleted then, and a saved one goes back to idle,
    /// where there's nothing left here to pause or stop.
    private var isOver: Bool {
        guard let item = items.first else { return true }
        return TimerDisplay(kind: item.spec.kind, run: item.run, at: .now).phase == .idle
    }

    private func content(_ item: TimerItem, display: TimerDisplay) -> some View {
        VStack(spacing: 8) {
            Text(display.stepLabel ?? (item.spec.title.isEmpty ? "Timer" : item.spec.title))
                .font(.title)
                .foregroundStyle(Theme.Palette.onStageSecondary)
                .lineLimit(1)
            Text(verbatim: TimerMath.clock(display.seconds))
                .font(.system(size: 300, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.1)
                .foregroundStyle(display.phase == .finished ? Theme.Palette.attention : Theme.Palette.onStage)
                .accessibilityLabel(display.phase == .finished ? "Time's up" : TimerMath.clock(display.seconds))
                .accessibilityAddTraits(.updatesFrequently)
            Text(caption(item, display: display))
                .font(.title3)
                .foregroundStyle(Theme.Palette.onStageSecondary)
            HStack(spacing: 16) {
                primaryButton(item, display: display)
                if display.phase == .finished {
                    // Nothing is left to stop, so this just clears it away.
                    Button("Done", systemImage: "checkmark") { timers.stop(id: item.uuid) }
                } else {
                    Button("Stop", systemImage: "stop.fill") { timers.stop(id: item.uuid) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(Theme.Palette.onStage)
            .padding(.top, 12)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { toggle(item) }
    }

    private func caption(_ item: TimerItem, display: TimerDisplay) -> String {
        switch display.phase {
        case .paused: "Paused. Tap to resume."
        case .finished: TimerMath.timesUp(item.spec.kind)
        default: "Tap to pause"
        }
    }

    @ViewBuilder private func primaryButton(_ item: TimerItem, display: TimerDisplay) -> some View {
        switch display.phase {
        case .paused:
            Button("Resume", systemImage: "play.fill") { toggle(item) }
        case .finished:
            Button("Restart", systemImage: "arrow.counterclockwise") {
                Task { await timers.start(id: item.uuid) }
            }
        default:
            Button("Pause", systemImage: "pause.fill") { toggle(item) }
        }
    }

    private func toggle(_ item: TimerItem) {
        let id = item.uuid
        let isPaused = item.run.isPaused
        Task {
            if isPaused {
                await timers.resume(id: id)
            } else {
                await timers.pause(id: id)
            }
        }
    }
}
