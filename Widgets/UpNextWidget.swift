import SwiftUI
import WidgetKit

/// The next few reminders, on the Home Screen and Lock Screen.
struct UpNextWidget: Widget {
    static let kind = "UpNext"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: UpNextProvider()) { entry in
            UpNextView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Up Next")
        .description("Your next reminders.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct UpNextEntry: TimelineEntry {
    let date: Date
    let items: [UpNextSnapshot.Item]
    let dueCount: Int
}

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry {
        UpNextEntry(
            date: .now, items: [UpNextSnapshot.Item(id: UUID(), title: "Call the dentist", date: .now.addingTimeInterval(3_600), isAlarm: false)],
            dueCount: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) {
        completion(entries(from: UpNextSnapshot.load(), now: .now).first ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        completion(Timeline(entries: entries(from: UpNextSnapshot.load(), now: .now), policy: .atEnd))
    }

    /// One entry now, and one as each reminder comes round, when it moves up to due.
    private func entries(from snapshot: UpNextSnapshot, now: Date) -> [UpNextEntry] {
        let upcoming = snapshot.items.filter { $0.date > now }
        var entries = [UpNextEntry(date: now, items: upcoming, dueCount: snapshot.dueCount)]
        for (index, item) in upcoming.enumerated() {
            entries.append(UpNextEntry(
                date: item.date, items: Array(upcoming.dropFirst(index + 1)), dueCount: snapshot.dueCount + index + 1))
        }
        return entries
    }
}

private struct UpNextView: View {
    @Environment(\.widgetFamily) private var family

    let entry: UpNextEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            if let next = entry.items.first {
                Label("\(next.date.formatted(date: .omitted, time: .shortened)) \(next.title)", systemImage: "bell.fill")
            } else {
                Label(dueText ?? "Nothing coming up", systemImage: "bell")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                if let next = entry.items.first {
                    Text(next.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(timeText(next.date))
                } else {
                    Text("Up Next")
                        .font(.headline)
                    Text(dueText ?? "Nothing coming up")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            list
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Up Next", systemImage: "bell.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.tint)
                Spacer()
                if let dueText {
                    Text(dueText)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            if entry.items.isEmpty {
                Spacer()
                Text("Nothing coming up")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(entry.items.prefix(family == .systemSmall ? 2 : 3)) { item in
                    VStack(alignment: .leading) {
                        Text(item.title)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(timeText(item.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dueText: String? {
        entry.dueCount > 0 ? "\(entry.dueCount) due" : nil
    }

    private func timeText(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return time }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
}
