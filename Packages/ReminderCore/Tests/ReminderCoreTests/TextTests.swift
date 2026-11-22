import Foundation
import Testing
@testable import ReminderCore

struct NotesChecklistTests {
    func item(_ text: String, _ isChecked: Bool = false) -> NotesChecklist.Line {
        .item(ChecklistItem(text: text, isChecked: isChecked))
    }

    @Test func parsesItemsInEveryCommonSpelling() {
        let notes = "Groceries\n- [ ] Milk\n* [x] Eggs\n[X] Bread\n  - [ ]   Jam\n• [ ] Tea"
        #expect(NotesChecklist.lines(notes) == [
            .text("Groceries"), item("Milk"), item("Eggs", true), item("Bread", true), item("Jam"), item("Tea"),
        ])
        #expect(NotesChecklist.progress(notes) == ChecklistProgress(done: 2, total: 5))
    }

    @Test func leavesLookAlikesAsText() {
        #expect(NotesChecklist.lines("- Milk\n[y] Eggs\n[] Bread") == [
            .text("- Milk"), .text("[y] Eggs"), .text("[] Bread"),
        ])
    }

    @Test func knowsWhatCountsAsAChecklist() {
        #expect(NotesChecklist.isChecklist("- [ ] Milk\n\n- [x] Eggs"))
        #expect(!NotesChecklist.isChecklist("Intro\n- [ ] Milk"))
        #expect(!NotesChecklist.isChecklist(""))
        #expect(!NotesChecklist.isChecklist("Just notes"))
    }

    @Test func makeChecklistConvertsEveryLineAndKeepsTicks() {
        let checklist = NotesChecklist.makeChecklist("Milk\n\n- Eggs\n- [x] Bread")
        #expect(checklist == "- [ ] Milk\n\n- [ ] Eggs\n- [x] Bread")
        #expect(NotesChecklist.isChecklist(checklist))
    }

    @Test func makePlainStripsTheMarkers() {
        #expect(NotesChecklist.makePlain("- [ ] Milk\n- [x] Bread\nNote") == "Milk\nBread\nNote")
    }

    @Test func checklistAndBackIsLossless() {
        let notes = "Milk\nEggs"
        #expect(NotesChecklist.makePlain(NotesChecklist.makeChecklist(notes)) == notes)
    }

    @Test func toggleFlipsOnlyTheChosenItem() {
        let notes = "Intro\n- [ ] Milk\n- [ ] Eggs"
        #expect(NotesChecklist.toggleItem(at: 1, in: notes) == "Intro\n- [ ] Milk\n- [x] Eggs")
        #expect(NotesChecklist.toggleItem(at: 0, in: "- [x] Milk") == "- [ ] Milk")
        #expect(NotesChecklist.toggleItem(at: 5, in: notes) == notes)
    }

    @Test func tickingOneItemLeavesTheOtherLinesAsWritten() {
        let notes = "Packing\n* [ ] Bag\n    - [ ] Socks\n    - [x] Shirts\n+ [ ] Passport"
        #expect(NotesChecklist.toggleItem(at: 0, in: notes) == "Packing\n* [x] Bag\n    - [ ] Socks\n    - [x] Shirts\n+ [ ] Passport")
        #expect(NotesChecklist.setItem(at: 2, isChecked: false, in: notes) == "Packing\n* [ ] Bag\n    - [ ] Socks\n    - [ ] Shirts\n+ [ ] Passport")
        #expect(NotesChecklist.toggleItem(at: 0, in: "\t[X] Bare") == "\t[ ] Bare")
    }

    @Test func previewSkipsBlankLinesAndMarkers() {
        #expect(NotesChecklist.preview("\n\n- [x] Call Sam\nMore") == "Call Sam")
        #expect(NotesChecklist.preview("  Plain  ") == "Plain")
        #expect(NotesChecklist.preview("  \n") == nil)
        #expect(NotesChecklist.preview("") == nil)
    }

    @Test func shareTextDrawsTheBoxes() {
        #expect(NotesChecklist.shareText("Shop\n- [ ] Milk\n- [x] Eggs") == "Shop\n☐ Milk\n☑ Eggs")
    }

    @Test func windowsLineEndingsSplitCleanly() {
        #expect(NotesChecklist.items("- [ ] A\r\n- [x] B").map(\.text) == ["A", "B"])
    }
}

struct DescribeTests {
    let start = local(2026, 10, 27)

    @Test func describesRepeats() {
        #expect(RuleDescriber.describe(nil, start: start) == "Does not repeat")
        #expect(RuleDescriber.describe(.daily, start: start) == "Every day")
        #expect(RuleDescriber.describe(.weekdays, start: start) == "Every weekday")
        #expect(RuleDescriber.describe(.weekends, start: start) == "Every weekend")
        #expect(RuleDescriber.describe(.weekly, start: start) == "Weekly on Tue")
        #expect(RuleDescriber.describe(.yearly, start: start) == "Every year")
        #expect(RuleDescriber.describe(RecurrenceRule(.days(interval: 3)), start: start) == "Every 3 days")
        #expect(RuleDescriber.describe(RecurrenceRule(.minutes(interval: 90)), start: start) == "Every 90 minutes")
        #expect(RuleDescriber.describe(RecurrenceRule(.hours(interval: 1)), start: start) == "Every hour")
        #expect(RuleDescriber.describe(RecurrenceRule(.weeks(interval: 2, on: [.friday, .monday])), start: start)
            == "Every 2 weeks on Mon, Fri")
    }

    @Test func describesMonthlyPatternsAndEnds() {
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: .day(31))), start: start)
            == "Monthly on day 31")
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: .lastDay)), start: start)
            == "Monthly on the last day")
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 3, on: .weekday(.tuesday, ordinal: 2))), start: start)
            == "Every 3 months on the 2nd Tuesday")
        let lastFriday = RecurrenceRule(.months(interval: 1, on: .weekday(.friday, ordinal: -1)), end: .afterOccurrences(6))
        #expect(RuleDescriber.describe(lastFriday, start: start) == "Monthly on the last Friday, 6 times")
        // Counting back from the last one, as the engine does.
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: .weekday(.monday, ordinal: -2))), start: start)
            == "Monthly on the second-to-last Monday")
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 2, on: .weekday(.sunday, ordinal: -3))), start: start)
            == "Every 2 months on the third-to-last Sunday")
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: .weekday(.monday, ordinal: -4))), start: start)
            == "Monthly on the fourth-to-last Monday")
        #expect(RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: .weekday(.monday, ordinal: -5))), start: start)
            == "Monthly on the fifth-to-last Monday")
        let untilNewYear = RecurrenceRule(.days(interval: 1), end: .onDate(LocalDate(year: 2027, month: 1, day: 1)))
        #expect(RuleDescriber.describe(untilNewYear, start: start) == "Every day, until 2027-01-01")
    }

    @Test func describesDurations() {
        #expect(RuleDescriber.duration(minutes: 45) == "45 min")
        #expect(RuleDescriber.duration(minutes: 60) == "1 hr")
        #expect(RuleDescriber.duration(minutes: 90) == "1 hr 30 min")
        #expect(RuleDescriber.duration(minutes: 480) == "8 hr")
        #expect(RuleDescriber.duration(minutes: 1_440) == "1 day")
        #expect(RuleDescriber.duration(minutes: 10_080) == "7 days")
    }

    @Test func describesNagAndDayMinder() {
        #expect(RuleDescriber.describe(Nag(intervalMinutes: 5, maxDurationMinutes: 60)) == "Every 5 min for up to 1 hr")
        #expect(RuleDescriber.describe(DayMinder(everyMinutes: 45, durationMinutes: 480), start: start)
            == "From 09:00 every 45 min for 8 hr (11 alerts)")
    }

    @Test func aDayMinderCutShortSaysWhenItReallyStops() {
        #expect(RuleDescriber.describe(DayMinder(everyMinutes: 5, durationMinutes: 960), start: start)
            == "From 09:00 every 5 min until 12:55 (48 alerts, the most allowed)")
        #expect(RuleDescriber.describe(DayMinder(everyMinutes: 15, durationMinutes: 960), start: start)
            == "From 09:00 every 15 min until 20:45 (48 alerts, the most allowed)")
        #expect(RuleDescriber.describe(DayMinder(everyMinutes: 1, durationMinutes: 60), start: start)
            == "From 09:00 every 5 min for 1 hr (13 alerts)")
    }

    @Test func aNagThatFitsHasNoLimit() {
        let nag = Nag(intervalMinutes: 5, maxDurationMinutes: 60)
        #expect(RuleDescriber.limit(of: nag, asAlarm: false) == nil)
        #expect(RuleDescriber.limit(of: nag, asAlarm: true) == nil)
    }

    @Test func aLongNagSaysWhenItWillNeedTheApp() {
        #expect(RuleDescriber.limit(of: Nag(intervalMinutes: 5, maxDurationMinutes: 480), asAlarm: false)
            == "iOS holds only 58 alerts at a time across all your reminders. After about 4 hr 40 min you'll be asked to open the app to line up the rest.")
    }

    @Test func alarmNagsSayHowOftenAndHowLong() {
        #expect(RuleDescriber.limit(of: Nag(intervalMinutes: 1, maxDurationMinutes: 30), asAlarm: true)
            == "Alarms can't nag more often than every 2 min.")
        #expect(RuleDescriber.limit(of: Nag(intervalMinutes: 2, maxDurationMinutes: 120), asAlarm: true)
            == "Only 15 alarms can wait at a time, so these stop after about 30 min unless you open the app to line up more.")
    }

    @Test func shareTextHasTheEssentials() {
        let reminder = ReminderSpec(
            title: "Water plants", notes: "- [ ] Ferns\n- [x] Cactus",
            trigger: .time(TimeTrigger(
                start: local(2026, 10, 27, 18, 0), recurrence: .weekly, preAlarmMinutes: [15, 60],
                nag: Nag(intervalMinutes: 5, maxDurationMinutes: 30))))
        let text = ShareFormatter.text(
            for: reminder, categoryName: "Home", calendar: newYork, locale: Locale(identifier: "en_US"))
        #expect(text.hasPrefix("Water plants\nWhen: Tuesday, October 27, 2026"))
        #expect(text.contains("Repeats: Weekly on Tue"))
        #expect(text.contains("Nag: Every 5 min for up to 30 min"))
        #expect(text.contains("Pre-alarms: 1 hr, 15 min before"))
        #expect(text.contains("Category: Home"))
        #expect(text.hasSuffix("\n\n☐ Ferns\n☑ Cactus"))
    }

    @Test func shareTextForAPlace() {
        let reminder = ReminderSpec(
            title: "Buy milk",
            trigger: .location(LocationTrigger(latitude: 0, longitude: 0, radius: 100, placeName: "Shop", onLeave: true)))
        let text = ShareFormatter.text(for: reminder, calendar: newYork, locale: Locale(identifier: "en_US"))
        #expect(text == "Buy milk\nWhere: Arriving at or leaving Shop")
    }
}

struct ChecklistSettingTests {
    private let notes = "Before\n- [ ] Milk\n- [x] Eggs"

    @Test func settingTicksAnItem() {
        #expect(NotesChecklist.setItem(at: 0, isChecked: true, in: notes) == "Before\n- [x] Milk\n- [x] Eggs")
    }

    @Test func settingUnticksAnItem() {
        #expect(NotesChecklist.setItem(at: 1, isChecked: false, in: notes) == "Before\n- [ ] Milk\n- [ ] Eggs")
    }

    @Test func settingWhatsAlreadyThereChangesNothing() {
        #expect(NotesChecklist.setItem(at: 1, isChecked: true, in: notes) == notes)
    }

    @Test func anIndexPastTheEndChangesNothing() {
        #expect(NotesChecklist.setItem(at: 9, isChecked: true, in: notes) == notes)
    }
}
