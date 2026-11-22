import ReminderCore
import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

/// A reminder's checklist inside its expanded notification, with items that can be ticked there and then.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    func didReceive(_ notification: UNNotification) {
        let info = notification.request.content.userInfo
        guard let delivered = info["notes"] as? String,
              let id = (info["reminderID"] as? String).flatMap(UUID.init(uuidString:))
        else { return }
        // The notification keeps the notes it was sent with, so ticks made here that the app hasn't taken in yet are
        // laid on top. Without this, opening it again would show them unticked.
        let notes = ChecklistTicks.pending(for: id).reduce(delivered) { notes, tick in tick.applied(to: notes) }

        children.forEach { child in
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        let host = UIHostingController(rootView: ChecklistView(reminderID: id, notes: notes))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let rows = NotesChecklist.items(notes).count
        preferredContentSize = CGSize(width: view.bounds.width, height: min(CGFloat(rows) * 44 + 16, 360))
    }
}

private struct ChecklistView: View {
    let reminderID: UUID

    @State var notes: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(NotesChecklist.items(notes).enumerated()), id: \.offset) { index, item in
                    Button {
                        notes = NotesChecklist.toggleItem(at: index, in: notes)
                        ChecklistTicks.append(ChecklistTick(
                            reminderID: reminderID, itemIndex: index, isChecked: !item.isChecked, itemText: item.text))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.isChecked ? Theme.Palette.accent : .secondary)
                            Text(item.text)
                                .strikethrough(item.isChecked)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item.isChecked ? .isSelected : [])
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}
