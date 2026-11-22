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

    /// What to show from a moment on: the reminders still to come, and how many are due by then.
    struct Moment: Hashable, Sendable {
        var date: Date
        var items: [Item]
        var dueCount: Int
    }

    /// One moment now, and one as each reminder comes round, when it moves up to due. The app only rewrites the
    /// snapshot when it runs, so any reminder that has already gone off by `now` counts as due too. Otherwise a
    /// widget reloaded later would drop the reminders that passed without adding them to the due count.
    func moments(from now: Date) -> [Moment] {
        let upcoming = items.filter { $0.date > now }
        let due = dueCount + items.count - upcoming.count
        var moments = [Moment(date: now, items: upcoming, dueCount: due)]
        for (index, item) in upcoming.enumerated() {
            moments.append(Moment(date: item.date, items: Array(upcoming.dropFirst(index + 1)), dueCount: due + index + 1))
        }
        return moments
    }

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
