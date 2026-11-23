import ReminderCore
import SwiftUI

/// What a reminder under Done shows when it's tapped: what was done and when, a way to take it back out of Done, and a
/// way into the editor. There's no time to move, since it's finished.
struct DoneReminderCard: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store

    let row: ReminderList.Row
    /// Takes it back out of Done, once the card has gone.
    let onReopen: () -> Void
    let onEdit: () -> Void

    var body: some View {
        let reminder = store.reminder(id: row.id) ?? row.reminder
        ScrollView {
            VStack(spacing: 20) {
                header(reminder)
                notes(reminder)
                VStack(spacing: 8) {
                    Button {
                        dismiss()
                        onReopen()
                    } label: {
                        Text("Reopen")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Theme.Palette.reopen)
                    if row.doneOccurrence != nil {
                        Text("Reopens only this time.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button(
                    AlertPopupView.repeats(reminder) ? "Edit Repeating Reminder" : "Edit Reminder", systemImage: "pencil",
                    action: onEdit)
            }
            .padding()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func header(_ reminder: ReminderSpec) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(Theme.Palette.done)
                .accessibilityHidden(true)
            Text(reminder.title.isEmpty ? "Reminder" : reminder.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            // "Done Today, 09:05 · Was due Today, 09:00", as the list says it.
            Text(ReminderFormat.subtitle(for: row, now: .now))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func notes(_ reminder: ReminderSpec) -> some View {
        if NotesChecklist.isChecklist(reminder.notes) {
            // A repeat's ticks were cleared for the next one when it was done, so the ticks there now belong to the
            // repeat still to come. Only a reminder that's finished altogether shows its own.
            if row.doneOccurrence == nil {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(NotesChecklist.items(reminder.notes).enumerated()), id: \.offset) { _, item in
                        Label {
                            Text(item.text)
                                .strikethrough(item.isChecked)
                        } icon: {
                            Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                        }
                        .foregroundStyle(.secondary)
                        .accessibilityValue(item.isChecked ? "Checked" : "Not checked")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if !reminder.notes.isEmpty {
            Text(reminder.notes)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
