import Foundation
import ReminderCore

/// Items ticked on an expanded notification. The extension can't reach the database, so it leaves them here for the
/// app to apply the next time it runs.
struct ChecklistTick: Codable, Hashable, Sendable {
    var reminderID: UUID
    var itemIndex: Int
    /// What it was set to, not "flip it". The notification can be out of date by the time this is read.
    var isChecked: Bool
    /// The item's words, so the tick still finds its item after others are added or moved. Nil in ticks left by an
    /// older version, which only knew the position.
    var itemText: String? = nil

    /// `notes` with this tick applied. The item is found by its words, and the position only picks between items
    /// that read the same. If no item reads that way any more, the notes are left as they are.
    func applied(to notes: String) -> String {
        guard let index = index(in: notes) else { return notes }
        return NotesChecklist.setItem(at: index, isChecked: isChecked, in: notes)
    }

    func index(in notes: String) -> Int? {
        let items = NotesChecklist.items(notes)
        guard let itemText else { return items.indices.contains(itemIndex) ? itemIndex : nil }
        return items.indices.filter { items[$0].text == itemText }.min { abs($0 - itemIndex) < abs($1 - itemIndex) }
    }
}

enum ChecklistTicks {
    private static var url: URL? {
        AppGroup.containerURL?.appending(path: "checklist-ticks.json")
    }

    static func append(_ tick: ChecklistTick) {
        guard let url else { return }
        let ticks = read() + [tick]
        if let data = try? JSONEncoder().encode(ticks) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Everything waiting, oldest first, leaving none behind.
    static func takeAll() -> [ChecklistTick] {
        let ticks = read()
        if !ticks.isEmpty, let url { try? FileManager.default.removeItem(at: url) }
        return ticks
    }

    /// What's waiting for one reminder, oldest first, left in place for the app.
    static func pending(for reminderID: UUID) -> [ChecklistTick] {
        read().filter { $0.reminderID == reminderID }
    }

    private static func read() -> [ChecklistTick] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ChecklistTick].self, from: data)) ?? []
    }
}
