import Foundation
import Testing
@testable import Evoke

struct UpNextSnapshotTests {
    let nine = Date(timeIntervalSince1970: 1_800_000_000)
    var ten: Date { nine.addingTimeInterval(3_600) }
    var eleven: Date { nine.addingTimeInterval(7_200) }

    private var snapshot: UpNextSnapshot {
        UpNextSnapshot(items: [
            UpNextSnapshot.Item(id: UUID(), title: "A", date: ten, isAlarm: false),
            UpNextSnapshot.Item(id: UUID(), title: "B", date: eleven, isAlarm: false),
        ], dueCount: 0)
    }

    @Test func eachReminderMovesUpToDueAsItComesRound() {
        let moments = snapshot.moments(from: nine)
        #expect(moments.map(\.dueCount) == [0, 1, 2])
        #expect(moments.map { $0.items.map(\.title) } == [["A", "B"], ["B"], []])
        #expect(moments.map(\.date) == [nine, ten, eleven])
    }

    /// The app doesn't run to rewrite the snapshot, so WidgetKit reloads from the old one.
    @Test func aReloadAfterRemindersPassedStillCountsThemDue() {
        let moments = snapshot.moments(from: eleven.addingTimeInterval(300))
        #expect(moments.count == 1)
        #expect(moments[0].items.isEmpty)
        #expect(moments[0].dueCount == 2)
    }

    @Test func aReloadPartWayThroughCarriesOnFromThere() {
        let moments = snapshot.moments(from: ten.addingTimeInterval(60))
        #expect(moments.map(\.dueCount) == [1, 2])
        #expect(moments.map { $0.items.map(\.title) } == [["B"], []])
    }
}
