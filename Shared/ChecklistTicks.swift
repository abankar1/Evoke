import Foundation

/// Items ticked on an expanded notification. The extension can't reach the database, so it leaves them here for the
/// app to apply the next time it runs.
struct ChecklistTick: Codable, Hashable, Sendable {
    var reminderID: UUID
    var itemIndex: Int
    /// What it was set to, not "flip it". The notification can be out of date by the time this is read.
    var isChecked: Bool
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

    private static func read() -> [ChecklistTick] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ChecklistTick].self, from: data)) ?? []
    }
}
