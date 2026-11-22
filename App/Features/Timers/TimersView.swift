import ReminderCore
import SwiftData
import SwiftUI
import TipKit

/// Tap, spin and go at the top, then what's running, then saved timers.
struct TimersView: View {
    private struct EditorRequest: Identifiable {
        let spec: TimerSpec
        let isNew: Bool
        var id: UUID { spec.id }
    }

    private struct SuperSizeRequest: Identifiable {
        let id: UUID
    }

    @Environment(TimerController.self) private var timers
    @Environment(AppSettings.self) private var settings
    @Query private var items: [TimerItem]
    @Query(sort: \CategoryItem.sortOrder) private var categoryItems: [CategoryItem]

    @State private var editor: EditorRequest?
    @State private var superSize: SuperSizeRequest?
    @State private var categoryFilter: UUID?
    @State private var isEditingQuickTimers = false

    private let superSizeTip = SuperSizeTip()

    var body: some View {
        NavigationStack {
            List {
                if !running.isEmpty {
                    Section("Running") {
                        TipView(superSizeTip)
                            .glassTip()
                            .listRowBackground(Color.clear)
                        ForEach(running, id: \.uuid, content: row)
                    }
                }
                QuickTimerSection { seconds, message, title in
                    Task { await timers.startQuick(duration: seconds, message: message, title: title) }
                } onEdit: {
                    isEditingQuickTimers = true
                }
                if !saved.isEmpty {
                    Section("Saved") {
                        ForEach(saved, id: \.uuid, content: row)
                    }
                }
            }
            .navigationTitle("Timers")
            .glassBars()
            .toolbar {
                // Filtering needs categories to choose between, and there are none until one is made in Settings.
                if !categoryItems.isEmpty || categoryFilter != nil {
                    ToolbarItem(placement: .topBarLeading) { filterMenu }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Timer", systemImage: "plus") {
                        editor = EditorRequest(
                            spec: TimerSpec(title: "", kind: .countdown(duration: 300), soundID: settings.defaultSoundID), isNew: true)
                    }
                }
            }
            .sheet(item: $editor) { request in
                TimerEditorView(spec: request.spec, isNew: request.isNew)
            }
            .sheet(isPresented: $isEditingQuickTimers) {
                QuickTimersEditorView()
            }
            .fullScreenCover(item: $superSize) { request in
                SuperSizeTimerView(timerID: request.id)
            }
        }
    }

    /// A quick timer can't be given a category, so it always shows. Hiding it would leave it running with no way to stop it.
    private var matching: [TimerItem] {
        items.filter { $0.isQuick || categoryFilter == nil || $0.spec.categoryID == categoryFilter }
    }

    private var running: [TimerItem] {
        matching.filter { $0.run.startedAt != nil || $0.run.isPaused }
            .sorted { ($0.run.startedAt ?? .distantFuture) < ($1.run.startedAt ?? .distantFuture) }
    }

    private var saved: [TimerItem] {
        matching.filter { $0.run.startedAt == nil && !$0.run.isPaused && !$0.isQuick }
            .sorted { $0.spec.title.localizedStandardCompare($1.spec.title) == .orderedAscending }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Category", selection: $categoryFilter) {
                Label("All Timers", systemImage: "tray.full").tag(UUID?.none)
                ForEach(categoryItems.map(\.spec)) { category in
                    Label(category.name, systemImage: category.symbolName).tag(UUID?.some(category.id))
                }
            }
        } label: {
            Label("Filter", systemImage: categoryFilter == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private func row(_ item: TimerItem) -> some View {
        let id = item.uuid
        let spec = item.spec
        return TimerRow(
            spec: spec, run: item.run,
            onStart: { Task { await timers.start(id: id) } },
            onPause: { Task { await timers.pause(id: id) } },
            onResume: { Task { await timers.resume(id: id) } },
            onStop: { timers.stop(id: id) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if item.run.startedAt != nil || item.run.isPaused {
                superSize = SuperSizeRequest(id: id)
            } else {
                editor = EditorRequest(spec: spec, isNew: false)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                timers.delete(id: id)
            }
            // A running timer's alarms were set from what it says now, so it stops before it changes.
            if !item.isQuick, item.run.startedAt == nil, !item.run.isPaused {
                Button("Edit", systemImage: "pencil") {
                    editor = EditorRequest(spec: spec, isNew: false)
                }
            }
        }
    }
}

private struct QuickTimerSection: View {
    @Environment(AppSettings.self) private var settings

    let onStart: (TimeInterval, String, String) -> Void
    let onEdit: () -> Void

    @State private var seconds: TimeInterval = 300
    @State private var message = ""
    @FocusState private var isMessageFocused: Bool

    var body: some View {
        // Each row would otherwise start its divider wherever its first text happens to be.
        Section {
            DurationPicker(seconds: $seconds)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            TextField("Message (optional)", text: $message)
                .focused($isMessageFocused)
                .submitLabel(.done)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Button {
                isMessageFocused = false
                onStart(seconds, message, "Timer")
                message = ""
            } label: {
                Label("Start", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(seconds < 1)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            ChipFlow(spacing: 8) {
                ForEach(settings.quickTimers) { preset in
                    Button("\(preset.name) \(TimerMath.clock(preset.duration))") {
                        onStart(preset.duration, "\(preset.name) is ready", preset.name)
                    }
                }
                // Beside the buttons it changes, and still there to add one if they've all been deleted.
                Button("Edit Quick Timers", systemImage: "pencil", action: onEdit)
                    .labelStyle(.iconOnly)
                    .tint(.secondary)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
    }
}

private struct TimerRow: View {
    let spec: TimerSpec
    let run: TimerRunState
    let onStart: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onStop: () -> Void

    var body: some View {
        // Only a running clock needs to tick.
        TimelineView(.periodic(from: .now, by: run.isRunning ? 1 : 3_600)) { context in
            let display = TimerDisplay(kind: spec.kind, run: run, at: context.date)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec.title.isEmpty ? "Timer" : spec.title)
                    Text(subtitle(display))
                        .font(.subheadline)
                        .foregroundStyle(display.phase == .finished ? Theme.Palette.attention : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(verbatim: TimerMath.clock(display.seconds))
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(display.phase == .paused ? .secondary : .primary)
                controls(display)
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func controls(_ display: TimerDisplay) -> some View {
        switch display.phase {
        case .idle:
            iconButton("Start", symbol: "play.fill", action: onStart)
        case .running:
            iconButton("Pause", symbol: "pause.fill", action: onPause)
            iconButton("Stop", symbol: "stop.fill", action: onStop)
        case .paused:
            iconButton("Resume", symbol: "play.fill", action: onResume)
            iconButton("Stop", symbol: "stop.fill", action: onStop)
        case .finished:
            // Nothing is left to stop, so this just clears it away. It also silences an alarm that's still ringing.
            iconButton("Restart", symbol: "arrow.counterclockwise", action: onStart)
            iconButton("Done", symbol: "checkmark", action: onStop)
        }
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
    }

    private func subtitle(_ display: TimerDisplay) -> String {
        switch display.phase {
        case .finished:
            return TimerMath.timesUp(spec.kind)
        case .paused:
            return "Paused"
        case .running where display.stepLabel != nil:
            return display.stepLabel ?? ""
        default:
            switch spec.kind {
            case .countdown: return spec.message
            case .countUp(let target): return target.map { "Counting up to \(TimerMath.clock($0))" } ?? "Counting up"
            case .queue(let steps): return steps.count == 1 ? "1 step" : "\(steps.count) steps"
            }
        }
    }
}

/// Hours, minutes and seconds on three wheels, from 1 second up to 7 days.
struct DurationPicker: View {
    @Binding var seconds: TimeInterval

    var body: some View {
        let total = Int(seconds)
        HStack(spacing: 0) {
            wheel("Hours", unit: "hr", range: 0...Int(TimerMath.maximumDuration) / 3_600, value: total / 3_600) { set(hours: $0, minutes: total % 3_600 / 60, seconds: total % 60) }
            wheel("Minutes", unit: "min", range: 0...59, value: total % 3_600 / 60) { set(hours: total / 3_600, minutes: $0, seconds: total % 60) }
            wheel("Seconds", unit: "sec", range: 0...59, value: total % 60) { set(hours: total / 3_600, minutes: total % 3_600 / 60, seconds: $0) }
        }
        .frame(height: 140)
    }

    private func set(hours: Int, minutes: Int, seconds: Int) {
        // The hours wheel can reach 168 with minutes still set, which would go past 7 days.
        self.seconds = min(TimeInterval(hours * 3_600 + minutes * 60 + seconds), TimerMath.maximumDuration)
    }

    private func wheel(
        _ name: String, unit: String, range: ClosedRange<Int>, value: Int, set: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            Picker(name, selection: Binding { value } set: { set($0) }) {
                ForEach(range, id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .accessibilityLabel(name)
            Text(unit)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .clipped()
    }
}
