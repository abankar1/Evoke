import Foundation
import Testing
@testable import ReminderCore

struct BackupTests {
    /// Touches every field type a backup can hold. Dates are whole seconds, the precision backups keep.
    func sample() -> BackupEnvelope {
        let stamp = Date(timeIntervalSince1970: 1_790_000_000)
        let category = CategorySpec(name: "Health", colorHex: "#34C759", symbolName: "heart.fill", sortOrder: 1)
        let nagging = ReminderSpec(
            title: "Take pills", notes: "- [ ] Morning\n- [x] Evening", categoryID: category.id,
            trigger: .time(TimeTrigger(
                start: local(2026, 10, 27), timeZoneID: "Europe/London",
                recurrence: RecurrenceRule(.weeks(interval: 2, on: [.friday, .monday]), end: .afterOccurrences(10)),
                preAlarmMinutes: [15, 60], nag: Nag(intervalMinutes: 5, maxDurationMinutes: 60))),
            alertStyle: .alarm, soundID: "bell-classic", snoozeMinutes: 5, createdAt: stamp)
        let monthly = ReminderSpec(
            title: "Pay rent",
            trigger: .time(TimeTrigger(
                start: local(2026, 11, 27),
                recurrence: RecurrenceRule(
                    .months(interval: 1, on: .weekday(.friday, ordinal: -1)),
                    end: .onDate(LocalDate(year: 2027, month: 12, day: 31))),
                dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))),
            isCompleted: true, completedAt: stamp, createdAt: stamp)
        let place = ReminderSpec(
            title: "Buy milk",
            trigger: .location(LocationTrigger(
                latitude: 40.7128, longitude: -74.006, radius: 150, placeName: "Shop", onLeave: true, repeats: true)),
            createdAt: stamp)
        let plain = ReminderSpec(title: "Someday", createdAt: stamp)
        let timers = [
            TimerSpec(title: "Eggs", message: "Done!", kind: .countdown(duration: 420), createdAt: stamp),
            TimerSpec(title: "Run", kind: .countUp(target: nil), alertStyle: .notification, createdAt: stamp),
            TimerSpec(
                title: "Workout",
                kind: .queue(steps: [
                    TimerStep(label: "Warm up", duration: 30), TimerStep(duration: 60, soundID: "bell-classic"),
                ]),
                categoryID: category.id, createdAt: stamp),
        ]
        let state = OccurrenceState(
            reminderID: nagging.id, occurrence: local(2026, 10, 27), doneAt: stamp,
            snoozedUntil: stamp.addingTimeInterval(600), snoozeCount: 2)
        return BackupEnvelope(
            exportedAt: stamp, appVersion: "1.0", categories: [category],
            reminders: [nagging, monthly, place, plain], timers: timers, occurrenceStates: [state])
    }

    @Test func roundTripsEverything() throws {
        let envelope = sample()
        #expect(try BackupCodec.decode(BackupCodec.encode(envelope)) == envelope)
    }

    @Test func encodingIsDeterministic() throws {
        let envelope = sample()
        #expect(try BackupCodec.encode(envelope) == BackupCodec.encode(envelope))
    }

    @Test func weekdaySetsEncodeSorted() throws {
        let encoded = try JSONEncoder().encode(WeekdaySet([.friday, .monday]))
        #expect(String(decoding: encoded, as: UTF8.self) == "[2,6]")
        #expect(try JSONDecoder().decode(WeekdaySet.self, from: encoded) == [.monday, .friday])
    }

    @Test func aBackupCarriesItsFormatAndVersion() throws {
        let json = String(decoding: try BackupCodec.encode(sample()), as: UTF8.self)
        #expect(json.contains(#""format" : "com.akshaybankar.nudge""#))
        #expect(json.contains(#""version" : 1"#))
    }

    @Test(arguments: ["{\"hello\":1}", "not json", "[]", "{\"format\":\"something.else\",\"version\":1}", "{\"format\":\"com.akshaybankar.nudge\"}"])
    func rejectsOtherFiles(text: String) {
        #expect(throws: BackupCodec.Failure.notABackup) {
            try BackupCodec.decode(Data(text.utf8))
        }
    }

    @Test func rejectsBackupsFromANewerApp() {
        let newer = #"{"format":"com.akshaybankar.nudge","version":99}"#
        #expect(throws: BackupCodec.Failure.unsupportedVersion(99)) {
            try BackupCodec.decode(Data(newer.utf8))
        }
    }

    @Test func suggestsADatedFileName() {
        #expect(BackupCodec.suggestedFileName(for: at(2026, 10, 27, 9, 5), calendar: newYork)
            == "Nudge Backup 2026-10-27 0905.nudgebackup")
    }
}
