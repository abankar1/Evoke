import ReminderCore
import SwiftUI

/// An hour or a day, earlier or later: the quick ways to move a reminder. A way it can't go, such as into the
/// past, is greyed out.
struct ShiftButtons: View {
    let isEnabled: (ReminderActions.Shift) -> Bool
    let onShift: (ReminderActions.Shift) -> Void

    var body: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                button(.hourEarlier)
                button(.hourLater)
            }
            GridRow {
                button(.dayEarlier)
                button(.dayLater)
            }
        }
    }

    private func button(_ shift: ReminderActions.Shift) -> some View {
        Button {
            Haptics.step()
            onShift(shift)
        } label: {
            Text(Self.title(shift))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(!isEnabled(shift))
        .accessibilityLabel(Self.spokenTitle(shift))
    }

    static func title(_ shift: ReminderActions.Shift) -> String {
        switch shift {
        case .hourEarlier: "−1 Hour"
        case .hourLater: "+1 Hour"
        case .dayEarlier: "−1 Day"
        case .dayLater: "+1 Day"
        }
    }

    static func spokenTitle(_ shift: ReminderActions.Shift) -> String {
        switch shift {
        case .hourEarlier: "1 hour earlier"
        case .hourLater: "1 hour later"
        case .dayEarlier: "1 day earlier"
        case .dayLater: "1 day later"
        }
    }
}

/// The time a reminder goes off next, which the buttons step an hour or a day at a time within what it allows.
/// Nothing is saved here: whoever shows it applies `picked` when the person is done. Its pieces are rows in a Form;
/// anywhere else, put it in a stack.
struct NextAlertPicker: View {
    let title: String
    let range: ReminderActions.MoveRange
    @Binding var picked: Date?
    /// Read once by the caller. Reading the clock on every redraw resets the picker as the buttons are tapped.
    let earliest: Date
    @Environment(ReminderStore.self) private var store

    var body: some View {
        let date = picked ?? range.current
        let latest = range.before.map { $0.addingTimeInterval(-60) } ?? .distantFuture
        let selection = Binding { date } set: { picked = min(max($0, earliest), latest) }
        // Pieces rather than one stack, like the picker inside it, so in a Form the chips keep their row.
        RelativeDatePicker(title: title, selection: selection, range: earliest...max(earliest, latest), calendar: store.calendar)
        ShiftButtons { shift in
            range.allows(ReminderActions.applying(shift, to: date, calendar: store.calendar), now: .now)
        } onShift: { shift in
            // No animation: the compact picker animates a new date through a numeric format, which flickers
            // when the buttons are tapped quickly.
            picked = ReminderActions.applying(shift, to: date, calendar: store.calendar)
        }
    }

    /// The picked time, if it's far enough from where the reminder is now to be a change.
    static func change(_ picked: Date?, from range: ReminderActions.MoveRange?) -> Date? {
        guard let picked, let range, abs(picked.timeIntervalSince(range.current)) >= 60 else { return nil }
        return picked
    }
}

/// Felt as well as seen: a firm tap for finishing something, and a lighter one for bringing it back.
enum Haptics {
    /// A small tap for each step of the hour and day buttons.
    @MainActor static func step() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    @MainActor static func done() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @MainActor static func reopened() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
