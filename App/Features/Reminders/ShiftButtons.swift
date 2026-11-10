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

/// Felt as well as seen: a firm tap for finishing something, and a lighter one for bringing it back.
enum Haptics {
    @MainActor static func done() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @MainActor static func reopened() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
