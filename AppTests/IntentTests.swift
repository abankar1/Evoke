import Foundation
import ReminderCore
import Testing
@testable import Nudge

struct IntentTests {
    @Test func minutesAreKeptInRange() {
        #expect(IntentMinutes.clamped(0, to: IntentMinutes.timerRange) == 1)
        #expect(IntentMinutes.clamped(-5, to: IntentMinutes.snoozeRange) == 1)
        #expect(IntentMinutes.clamped(25, to: IntentMinutes.snoozeRange) == 25)
        #expect(IntentMinutes.clamped(Int.max, to: IntentMinutes.timerRange) == 10_080)
    }

    /// Multiplying a huge number of minutes by 60 as an Int would crash.
    @Test func secondsDontOverflow() {
        #expect(IntentMinutes.seconds(10) == 600)
        #expect(IntentMinutes.seconds(Int.max) > 0)
    }

    /// A burst of saves tells Siri the names once, after it's over.
    @MainActor @Test func siriIsToldTheNamesOnceAfterABurstOfChanges() async throws {
        var updates = 0
        let updater = ShortcutNamesUpdater(delay: .milliseconds(50)) { updates += 1 }
        for _ in 0..<5 { updater.namesMayHaveChanged() }
        #expect(updates == 0)
        try await Task.sleep(for: .milliseconds(500))
        #expect(updates == 1)
        updater.updateNow()
        #expect(updates == 2)
    }

    @Test func onlyADueOrSnoozedReminderCanBeSnoozed() {
        #expect(SnoozeReminderIntent.canSnooze(ReminderStatus(section: .due)))
        let snoozedUntil = Date.now.addingTimeInterval(600)
        #expect(SnoozeReminderIntent.canSnooze(ReminderStatus(section: .today, nextDate: snoozedUntil, snoozedUntil: snoozedUntil)))
        // An older snooze that ends after the next time it's set for doesn't make that next one snoozable.
        #expect(!SnoozeReminderIntent.canSnooze(ReminderStatus(
            section: .today, nextDate: .now.addingTimeInterval(300), snoozedUntil: .now.addingTimeInterval(3_600))))
        #expect(!SnoozeReminderIntent.canSnooze(ReminderStatus(section: .upcoming, nextDate: .now.addingTimeInterval(86_400))))
        #expect(!SnoozeReminderIntent.canSnooze(ReminderStatus(section: .today, nextDate: .now.addingTimeInterval(600))))
    }
}
