import ReminderCore
import SwiftUI

/// What a reminder looks like when it goes off with the app open, or when one in Due is tapped. A picker holds the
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
            if picked == nil { picked = coordinator.moveRange(reference.reminderID)?.current }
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

    /// The time it'll go off, which the buttons move an hour or a day at a time, within what the reminder allows.
    private func picker(_ range: ReminderActions.MoveRange) -> some View {
        let date = picked ?? range.current
        let earliest = Date.now
        let latest = range.before.map { $0.addingTimeInterval(-60) } ?? .distantFuture
        let selection = Binding { date } set: { picked = min(max($0, earliest), latest) }
        return VStack(spacing: 12) {
            // The label sits above, so the date has the whole width. Squeezed beside it, iOS shortens some dates to
            // numbers and the format flicks back and forth as the buttons step it.
            VStack(alignment: .leading, spacing: 6) {
                Text("Remind at")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                DatePicker("Remind at", selection: selection, in: earliest...max(earliest, latest), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShiftButtons { shift in
                range.allows(ReminderActions.applying(shift, to: date, calendar: store.calendar), now: .now)
            } onShift: { shift in
                withAnimation { picked = ReminderActions.applying(shift, to: date, calendar: store.calendar) }
            }
        }
    }

    /// Saves the picked time, if it's been changed, and closes. Marking a reminder done is for the list.
    private func doneButton(_ reminder: ReminderSpec) -> some View {
        Button {
            let id = reminder.id
            let range = coordinator.moveRange(id)
            let target = picked
            dismiss()
            guard let range, let target, abs(target.timeIntervalSince(range.current)) >= 60 else { return }
            Task { await coordinator.move(id, to: target) }
        } label: {
            Text("Done")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}
