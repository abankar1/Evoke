import EvokeCore
import SwiftData
import SwiftUI

/// A timer as the editor sees it: every kind's fields at once, so switching kind doesn't lose what's been entered.
struct TimerDraft {
    enum Kind: String, CaseIterable, Identifiable {
        case countdown = "Countdown"
        case countUp = "Count Up"
        case queue = "Queue"

        var id: String { rawValue }
    }

    var title: String
    var message: String
    var kind: Kind
    var duration: TimeInterval
    var hasTarget: Bool
    var target: TimeInterval
    var steps: [TimerStep]
    var alertStyle: AlertStyle
    var soundID: String
    var categoryID: UUID?

    init(spec: TimerSpec) {
        title = spec.title
        message = spec.message
        alertStyle = spec.alertStyle
        soundID = spec.soundID
        categoryID = spec.categoryID
        duration = 300
        hasTarget = false
        target = 600
        steps = []
        switch spec.kind {
        case .countdown(let length):
            kind = .countdown
            duration = length
        case .countUp(let goal):
            kind = .countUp
            hasTarget = goal != nil
            target = goal ?? target
        case .queue(let queue):
            kind = .queue
            steps = queue
        }
    }

    var isValid: Bool {
        switch kind {
        case .countdown: duration >= 1
        case .countUp: !hasTarget || target >= 1
        case .queue: !steps.isEmpty && steps.allSatisfy { $0.duration >= 1 }
        }
    }

    func applied(to spec: TimerSpec) -> TimerSpec {
        var updated = spec
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.message = message
        updated.alertStyle = alertStyle
        updated.soundID = soundID
        updated.categoryID = categoryID
        updated.kind = switch kind {
        case .countdown: .countdown(duration: TimerMath.clampedDuration(duration))
        case .countUp: .countUp(target: hasTarget ? TimerMath.clampedDuration(target) : nil)
        case .queue: .queue(steps: steps)
        }
        return updated
    }
}

struct TimerEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TimerController.self) private var timers
    @Environment(AlertCoordinator.self) private var coordinator
    @Query(sort: \CategoryItem.sortOrder) private var categoryItems: [CategoryItem]

    let spec: TimerSpec
    let isNew: Bool

    @State private var draft: TimerDraft

    init(spec: TimerSpec, isNew: Bool) {
        self.spec = spec
        self.isNew = isNew
        _draft = State(initialValue: TimerDraft(spec: spec))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(TimerDraft.Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                kindSection
                alertSection
                if !isNew {
                    Section {
                        Button("Delete Timer", role: .destructive) {
                            timers.delete(id: spec.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Timer" : "Edit Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        timers.save(draft.applied(to: spec))
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
    }

    @ViewBuilder private var kindSection: some View {
        switch draft.kind {
        case .countdown:
            Section("Length") {
                DurationPicker(seconds: $draft.duration)
            }
        case .countUp:
            Section {
                Toggle("Alert at a Target", isOn: $draft.hasTarget.animation())
                if draft.hasTarget {
                    DurationPicker(seconds: $draft.target)
                }
            } footer: {
                Text("Keeps counting after the target.")
            }
        case .queue:
            Section {
                ForEach($draft.steps) { $step in
                    NavigationLink {
                        TimerStepEditor(step: $step)
                    } label: {
                        LabeledContent(step.label.isEmpty ? "Step" : step.label, value: TimerMath.clock(step.duration))
                    }
                }
                .onDelete { draft.steps.remove(atOffsets: $0) }
                .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
                Button("Add Step", systemImage: "plus") {
                    draft.steps.append(TimerStep(label: "Step \(draft.steps.count + 1)", duration: draft.steps.last?.duration ?? 60))
                }
            } header: {
                Text("Steps")
            } footer: {
                if let total = TimerMath.totalDuration(of: .queue(steps: draft.steps)), total > 0 {
                    Text("\(TimerMath.clock(total)) in all. Steps run one after another, with an alert at the end of each.")
                }
            }
        }
    }

    private var alertSection: some View {
        Section {
            TextField("Message when it ends", text: $draft.message)
            // Before iOS 26.1 there are no alarms, so nothing to choose.
            if AlarmSupport.isAvailable {
                Picker("Alert", selection: $draft.alertStyle) {
                    Text("Notification").tag(AlertStyle.notification)
                    Text("Alarm").tag(AlertStyle.alarm)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            NavigationLink {
                SoundPickerView(selection: $draft.soundID)
            } label: {
                LabeledContent("Sound", value: SoundCatalog.shared.name(id: draft.soundID))
            }
            Picker("Category", selection: $draft.categoryID) {
                Text("None").tag(UUID?.none)
                ForEach(categoryItems.map(\.spec)) { category in
                    Text(category.name).tag(UUID?.some(category.id))
                }
            }
        } footer: {
            if draft.alertStyle == .alarm, !AlarmSupport.isAvailable {
                Text("Alarms need iOS 26.1 or later, so this will arrive as a notification.")
            } else if draft.alertStyle == .alarm, coordinator.alarmAccess == .denied {
                Text("Alarms are turned off for Evoke in Settings, so this will arrive as a notification.")
            }
        }
    }
}

private struct TimerStepEditor: View {
    @Binding var step: TimerStep

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $step.label)
            }
            Section("Length") {
                DurationPicker(seconds: $step.duration)
            }
            Section {
                NavigationLink {
                    SoundPickerView(selection: $step.soundID, inheritedName: "Same as Timer")
                } label: {
                    LabeledContent("Sound", value: step.soundID.map(SoundCatalog.shared.name(id:)) ?? "Same as Timer")
                }
            }
        }
        .navigationTitle(step.label.isEmpty ? "Step" : step.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}
