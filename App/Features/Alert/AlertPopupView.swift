import ReminderCore
import SwiftUI

/// What a reminder looks like when it goes off with the app open: Done, Snooze, and a panel that drops down with
/// more ways to snooze.
struct AlertPopupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store
    @Environment(AlertCoordinator.self) private var coordinator

    let reference: AlertReference
    /// Shown as a way into the editor when the pop-up was opened from the list.
    var onEdit: (() -> Void)?

    @State private var detent = PresentationDetent.medium
    @State private var showsSnoozeOptions = false
    @State private var showsDatePicker = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let reminder = store.reminder(id: reference.reminderID) {
                    header(reminder)
                    notes(reminder)
                    actions(reminder)
                    if let onEdit {
                        Button("Edit Reminder", systemImage: "pencil", action: onEdit)
                    }
                } else {
                    // Deleted between the alert firing and now.
                    ContentUnavailableView("Reminder Removed", systemImage: "bell.slash")
                }
            }
            .padding()
        }
        .onChange(of: showsSnoozeOptions) { _, isShowing in
            // They don't all fit at the pop-up's first height.
            if isShowing { detent = .large }
        }
        .sheet(isPresented: $showsDatePicker) {
            SnoozeDatePicker { snooze(until: $0) }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    private func header(_ reminder: ReminderSpec) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.badge.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, options: .nonRepeating)
                .accessibilityHidden(true)
            Text(reminder.title.isEmpty ? "Reminder" : reminder.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func notes(_ reminder: ReminderSpec) -> some View {
        let items = NotesChecklist.items(reminder.notes)
        if NotesChecklist.isChecklist(reminder.notes) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    Button {
                        store.toggleChecklistItem(at: index, reminderID: reminder.id)
                    } label: {
                        Label {
                            Text(item.text)
                                .foregroundStyle(.primary)
                                .strikethrough(item.isChecked)
                        } icon: {
                            Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    .accessibilityAddTraits(item.isChecked ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if !reminder.notes.isEmpty {
            Text(reminder.notes)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actions(_ reminder: ReminderSpec) -> some View {
        VStack(spacing: 12) {
            Button {
                run { await coordinator.finishAlert(reference) }
            } label: {
                Label("Done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if case .time = reminder.trigger {
                Button {
                    snooze(minutes: reminder.snoozeMinutes)
                } label: {
                    Label("Snooze \(RuleDescriber.duration(minutes: reminder.snoozeMinutes))", systemImage: "zzz")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                HStack(spacing: 12) {
                    delayButton("+1 Hour", by: .hour, accessibilityLabel: "Put off 1 hour")
                    delayButton("+1 Day", by: .day, accessibilityLabel: "Put off 1 day")
                }

                DisclosureGroup("More Snooze Options", isExpanded: $showsSnoozeOptions.animation()) {
                    snoozeOptions
                        .padding(.top, 8)
                }
            }
        }
    }

    private func delayButton(_ title: String, by delay: ReminderActions.Delay, accessibilityLabel: String) -> some View {
        Button {
            run { await coordinator.delay(reference.reminderID, by: delay) }
        } label: {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityLabel(accessibilityLabel)
    }

    private var snoozeOptions: some View {
        ChipFlow(spacing: 8) {
            ForEach(SnoozeChoice.quickMinutes, id: \.self) { minutes in
                Button(RuleDescriber.duration(minutes: minutes)) {
                    snooze(minutes: minutes)
                }
            }
            Button("Tomorrow") {
                snooze(until: coordinator.tomorrowMorning)
            }
            Button("Pick…") {
                showsDatePicker = true
            }
            .accessibilityLabel("Pick a date and time")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }

    private func snooze(minutes: Int) {
        snooze(until: .now.addingTimeInterval(TimeInterval(minutes * 60)))
    }

    private func snooze(until date: Date) {
        run { await coordinator.snooze(reference.reminderID, until: date, occurrence: reference.occurrence) }
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        dismiss()
        Task { await action() }
    }
}

/// Any date and time to snooze until.
private struct SnoozeDatePicker: View {
    @Environment(\.dismiss) private var dismiss

    let onSnooze: (Date) -> Void

    @State private var date = Date.now.addingTimeInterval(3_600)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    DatePicker("Snooze Until", selection: $date, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                    Button {
                        // Nothing stops the chosen moment going by while this is open.
                        onSnooze(max(date, .now.addingTimeInterval(60)))
                    } label: {
                        Label("Snooze Until \(ReminderFormat.when(date, now: .now))", systemImage: "zzz")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .padding()
            }
            .navigationTitle("Snooze Until")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
