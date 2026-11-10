import ReminderCore
import SwiftUI

/// What a reminder looks like when it goes off with the app open, or when one in Due is tapped: Done, and moving it
/// an hour or a day either way. It stays open after a move, showing where the reminder went, so a move can be undone.
struct AlertPopupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store
    @Environment(AlertCoordinator.self) private var coordinator

    let reference: AlertReference
    /// Shown as a way into the editor when the pop-up was opened from the list.
    var onEdit: (() -> Void)?

    /// The store doesn't announce its changes, so this marks each move for the view to read things again.
    @State private var revision = 0

    var body: some View {
        // Read again each minute too, as the reminder can go off again or reach its time while this is open.
        TimelineView(.everyMinute) { context in
            ScrollView {
                VStack(spacing: 20) {
                    if let reminder = store.reminder(id: reference.reminderID) {
                        header(reminder)
                        notes(reminder)
                        actions(reminder, minute: context.date)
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
        }
        .presentationDetents([.medium, .large])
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
            let when = whenText(reminder)
            if !when.isEmpty {
                Text(when)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .padding(.top, 12)
    }

    /// When it went off or goes off next, as the list says it, kept up to date as it's moved.
    private func whenText(_ reminder: ReminderSpec) -> String {
        _ = revision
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

    private func actions(_ reminder: ReminderSpec, minute: Date) -> some View {
        VStack(spacing: 12) {
            Button {
                Haptics.done()
                dismiss()
                Task { await coordinator.finishAlert(reference) }
            } label: {
                Label("Done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if case .time = reminder.trigger {
                ShiftButtons(reminderID: reminder.id, revision: revision &+ Int(minute.timeIntervalSince1970 / 60)) { shift in
                    Task {
                        await coordinator.shift(reminder.id, by: shift)
                        withAnimation { revision += 1 }
                    }
                }
            }
        }
    }
}
