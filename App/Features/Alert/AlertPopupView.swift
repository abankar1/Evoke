import ReminderCore
import SwiftUI

/// What a reminder looks like when it goes off with the app open, or when an open one is tapped in the list. A picker holds the
/// time it'll go off, which the hour and day buttons move, and nothing changes until Done saves it.
struct AlertPopupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store
    @Environment(AlertCoordinator.self) private var coordinator

    let reference: AlertReference
    /// Shown as a way into the editor when the pop-up was opened from the list.
    var onEdit: (() -> Void)?

    /// The time chosen so far. Nil until the pop-up has read where the reminder is.
    @State private var picked: Date?
    /// The picker's earliest time, read once. Reading the clock on every redraw resets the picker as the buttons are tapped.
    @State private var openedAt = Date.now
    /// Where it was when the pop-up opened. Done compares the pick with this, not with now, so a due reminder left
    /// open for a while isn't moved by the clock alone.
    @State private var opening: ReminderActions.MoveRange?

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let reminder = store.reminder(id: reference.reminderID) {
                    header(reminder)
                    notes(reminder)
                    if case .time = reminder.trigger, let range = coordinator.moveRange(reminder.id) {
                        picker(range)
                    }
                    doneButton(reminder)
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
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if picked == nil {
                opening = coordinator.moveRange(reference.reminderID)
                picked = opening?.current
            }
        }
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
            let when = whenText(reminder)
            if !when.isEmpty {
                Text(when)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 12)
    }

    /// When it went off or goes off next, as the list says it.
    private func whenText(_ reminder: ReminderSpec) -> String {
        guard case .time = reminder.trigger else { return "" }
        let now = Date.now
        return ReminderFormat.subtitle(for: ReminderList.Row(reminder: reminder, status: store.status(of: reminder, now: now)), now: now)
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

    private func picker(_ range: ReminderActions.MoveRange) -> some View {
        NextAlertPicker(title: "Remind at", range: range, picked: $picked, earliest: openedAt)
    }

    /// Saves the picked time, if it's been changed, and closes. Marking a reminder done is for the list.
    private func doneButton(_ reminder: ReminderSpec) -> some View {
        Button {
            let id = reminder.id
            let target = NextAlertPicker.change(picked, from: opening)
            dismiss()
            guard let target else { return }
            Task { await coordinator.move(id, to: target) }
        } label: {
            Text("Done")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}
