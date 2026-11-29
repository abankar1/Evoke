import EvokeCore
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
    /// Marks it done for the list, which shows it going. Without one, Done here marks it done itself.
    var onMarkDone: (() -> Void)?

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
                    // Where it was when the pop-up opened, so the chips hold still while it's open.
                    if case .time(let trigger) = reminder.trigger, let range = opening ?? coordinator.moveRange(reminder.id) {
                        picker(range, repeats: trigger.recurrence != nil)
                    }
                    doneButton(reminder)
                    if let onEdit {
                        // A repeating reminder's editor is about every repeat, not just this one.
                        Button(Self.repeats(reminder) ? "Edit Repeating Reminder" : "Edit Reminder", systemImage: "pencil", action: onEdit)
                    }
                } else {
                    // Deleted between the alert firing and now.
                    ContentUnavailableView("Reminder Removed", systemImage: "bell.slash")
                }
            }
            .padding()
        }
        .cardSheet()
        .onAppear {
            // Nothing is picked until the buttons or the picker are touched, so Done leaves the time alone.
            if opening == nil { opening = coordinator.moveRange(reference.reminderID) }
        }
    }

    private func header(_ reminder: ReminderSpec) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.badge.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .bounceOnce()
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

    private func picker(_ range: ReminderActions.MoveRange, repeats: Bool) -> some View {
        VStack(spacing: 12) {
            NextAlertPicker(title: "Remind at", range: range, picked: $picked, earliest: openedAt)
            if repeats {
                // This card is about one time. The reminder itself, every repeat, is changed in its editor.
                Text("Moves only this time.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    static func repeats(_ reminder: ReminderSpec) -> Bool {
        guard case .time(let trigger) = reminder.trigger else { return false }
        return trigger.recurrence != nil
    }

    /// Done marks it done. Once the time's been changed the button reads Save instead, and moves it there.
    private func doneButton(_ reminder: ReminderSpec) -> some View {
        let target = NextAlertPicker.change(picked, from: opening)
        return Button {
            let id = reminder.id
            let reference = reference
            let isFromList = onEdit != nil
            let onMarkDone = onMarkDone
            Haptics.done()
            dismiss()
            if target == nil, isFromList, let onMarkDone { return onMarkDone() }
            Task {
                if let target {
                    await coordinator.move(id, to: target)
                } else if isFromList {
                    await coordinator.markDone(id)
                } else {
                    // Just as Done on the notification or alarm would.
                    await coordinator.finishAlert(reference)
                }
            }
        } label: {
            Text(target == nil ? "Done" : "Save")
                .frame(maxWidth: .infinity)
                .contentTransition(.identity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

private extension View {
    /// One bounce as it appears. iOS 17 can only bounce a symbol when a value changes, so there it stays still.
    @ViewBuilder func bounceOnce() -> some View {
        if #available(iOS 18.0, *) {
            symbolEffect(.bounce, options: .nonRepeating)
        } else {
            self
        }
    }
}
