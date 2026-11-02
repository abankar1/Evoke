import ReminderCore
import SwiftUI

/// The buttons under Quick Timer: change, reorder or delete them, or add more, up to `QuickTimerPreset.limit`.
struct QuickTimersEditorView: View {
    /// What the editor sheet is open for.
    private struct EditorRequest: Identifiable {
        let preset: QuickTimerPreset
        let isNew: Bool
        var id: UUID { preset.id }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    @State private var editor: EditorRequest?

    private var isFull: Bool { settings.quickTimers.count >= QuickTimerPreset.limit }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.quickTimers) { preset in
                        Button {
                            editor = EditorRequest(preset: preset, isNew: false)
                        } label: {
                            LabeledContent {
                                Text(TimerMath.length(preset.duration))
                            } label: {
                                Text(preset.name)
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .onDelete { settings.quickTimers.remove(atOffsets: $0) }
                    .onMove { settings.quickTimers.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    if !settings.quickTimers.isEmpty {
                        Text(isFull
                            ? "That's \(QuickTimerPreset.limit), the most there can be. Delete one to make room for another."
                            : "You can have up to \(QuickTimerPreset.limit). Swipe left on one to delete it.")
                    }
                }
            }
            .overlay {
                if settings.quickTimers.isEmpty {
                    ContentUnavailableView(
                        "No Quick Timers", systemImage: "timer",
                        description: Text("Tap + to add a timer you can start with one tap."))
                }
            }
            .navigationTitle("Quick Timers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Quick Timer", systemImage: "plus") {
                        editor = EditorRequest(preset: QuickTimerPreset(name: "", duration: 300), isNew: true)
                    }
                    .disabled(isFull)
                }
                ToolbarItem(placement: .secondaryAction) {
                    EditButton()
                }
            }
            .sheet(item: $editor) { request in
                QuickTimerEditorView(preset: request.preset, isNew: request.isNew) { saved in
                    settings.quickTimers = QuickTimerPreset.saving(saved, in: settings.quickTimers)
                } onDelete: {
                    settings.quickTimers.removeAll { $0.id == request.preset.id }
                }
            }
        }
    }
}

/// One quick timer's name and length.
private struct QuickTimerEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var seconds: TimeInterval

    private let preset: QuickTimerPreset
    private let isNew: Bool
    private let onSave: (QuickTimerPreset) -> Void
    private let onDelete: () -> Void

    init(
        preset: QuickTimerPreset, isNew: Bool, onSave: @escaping (QuickTimerPreset) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.preset = preset
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: preset.name)
        _seconds = State(initialValue: preset.duration)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                }
                Section("Length") {
                    DurationPicker(seconds: $seconds)
                }
                if !isNew {
                    Section {
                        Button("Delete Quick Timer", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Quick Timer" : "Edit Quick Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(QuickTimerPreset(id: preset.id, name: trimmedName, duration: seconds))
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty || seconds < 1)
                }
            }
        }
    }
}
