import Foundation

/// What the Up Next widget shows. The app writes it, because a widget can't run the planner or open the database.
struct UpNextSnapshot: Codable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable, Identifiable {
        var id: UUID
        var title: String
        var date: Date
        var isAlarm: Bool
    }

    /// Soonest first.
    var items: [Item] = []
    var dueCount = 0

    private static var url: URL? {
        AppGroup.containerURL?.appending(path: "up-next.json")
    }

    static func load() -> UpNextSnapshot {
        guard let url, let data = try? Data(contentsOf: url) else { return UpNextSnapshot() }
        return (try? JSONDecoder().decode(UpNextSnapshot.self, from: data)) ?? UpNextSnapshot()
    }

    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
