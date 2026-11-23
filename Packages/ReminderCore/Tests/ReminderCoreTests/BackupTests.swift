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
        #expect(json.contains(#""format" : "com.akshaybankar.evoke""#))
        #expect(json.contains(#""version" : 1"#))
    }

    @Test(arguments: ["{\"hello\":1}", "not json", "[]", "{\"format\":\"something.else\",\"version\":1}", "{\"format\":\"com.akshaybankar.evoke\"}"])
    func rejectsOtherFiles(text: String) {
        #expect(throws: BackupCodec.Failure.notABackup) {
            try BackupCodec.decode(Data(text.utf8))
        }
    }

    @Test func rejectsBackupsFromANewerApp() {
        let newer = #"{"format":"com.akshaybankar.evoke","version":99}"#
        #expect(throws: BackupCodec.Failure.unsupportedVersion(99)) {
            try BackupCodec.decode(Data(newer.utf8))
        }
    }

    @Test func suggestsADatedFileName() {
        #expect(BackupCodec.suggestedFileName(for: at(2026, 10, 27, 9, 5), calendar: newYork)
            == "Evoke Backup 2026-10-27 0905.evokebackup")
        #expect(BackupCodec.suggestedFileName(for: at(2026, 10, 27, 9, 5), calendar: newYork, copy: 2)
            == "Evoke Backup 2026-10-27 0905 2.evokebackup")
    }

    @Test func laterCopiesInTheSameMinuteCountAsNewer() {
        let names = [1, 2, 9, 10].map { BackupCodec.suggestedFileName(for: at(2026, 10, 27, 9, 5), calendar: newYork, copy: $0) }
        let nextMinute = BackupCodec.suggestedFileName(for: at(2026, 10, 27, 9, 6), calendar: newYork)
        let all = names + [nextMinute]
        #expect(all.shuffled().sorted(by: BackupCodec.isNewer) == all.reversed())
    }

    /// Numbers far past anything the app saves, as a crafted file could carry.
    func outOfRange() -> BackupEnvelope {
        let huge = Int.max
        let ticking = ReminderSpec(
            title: "Every minute",
            trigger: .time(TimeTrigger(
                start: LocalDateTime(year: huge, month: 13, day: 40, hour: 25, minute: 99),
                recurrence: RecurrenceRule(.minutes(interval: huge), end: .onDate(LocalDate(year: huge, month: 2, day: 31))),
                preAlarmMinutes: [huge], nag: Nag(intervalMinutes: huge, maxDurationMinutes: huge),
                dayMinder: DayMinder(everyMinutes: huge, durationMinutes: huge))),
            snoozeMinutes: huge)
        let daily = ReminderSpec(title: "Daily", trigger: .time(TimeTrigger(start: local(2026, 10, 1), recurrence: RecurrenceRule(.days(interval: huge)))))
        let monthly = ReminderSpec(
            title: "Monthly",
            trigger: .time(TimeTrigger(start: local(2026, 10, 1), recurrence: RecurrenceRule(.months(interval: huge, on: .weekday(.friday, ordinal: huge))))))
        let timer = TimerSpec(title: "Forever", kind: .countdown(duration: 1e300))
        let state = OccurrenceState(reminderID: ticking.id, occurrence: local(2026, 10, 1), snoozeCount: huge)
        return BackupEnvelope(exportedAt: Date(timeIntervalSince1970: 1_790_000_000), reminders: [ticking, daily, monthly], timers: [timer], occurrenceStates: [state])
    }

    @Test func numbersOutOfRangeArePulledBackIn() throws {
        let envelope = try BackupCodec.decode(BackupCodec.encode(outOfRange()))
        guard case .time(let ticking) = envelope.reminders[0].trigger else { Issue.record("Lost the trigger"); return }
        #expect(ticking.start == LocalDateTime(year: 2200, month: 12, day: 31, hour: 23, minute: 59))
        #expect(ticking.recurrence == RecurrenceRule(.minutes(interval: 999), end: .onDate(LocalDate(year: 2200, month: 2, day: 28))))
        #expect(ticking.preAlarmMinutes == [366 * 1_440])
        #expect(ticking.nag == Nag(intervalMinutes: 7 * 1_440, maxDurationMinutes: 7 * 1_440))
        #expect(ticking.dayMinder == DayMinder(everyMinutes: 1_440, durationMinutes: 1_440))
        #expect(envelope.reminders[0].snoozeMinutes == 1_440)
        guard case .time(let monthly) = envelope.reminders[2].trigger else { Issue.record("Lost the trigger"); return }
        #expect(monthly.recurrence?.frequency == .months(interval: 999, on: .weekday(.friday, ordinal: 5)))
        #expect(envelope.timers[0].kind == .countdown(duration: TimerMath.maximumDuration))
        #expect(envelope.occurrenceStates[0].snoozeCount == 10_000)
    }

    /// Before the check these trapped on overflow, so the app crashed each time it opened.
    @Test func anOutOfRangeFileCanBeScheduled() throws {
        let envelope = try BackupCodec.decode(BackupCodec.encode(outOfRange()))
        let now = at(2026, 10, 27)
        for reminder in envelope.reminders {
            guard case .time(let trigger) = reminder.trigger else { continue }
            _ = RecurrenceEngine.occurrences(
                start: trigger.start, rule: trigger.recurrence, calendar: newYork,
                from: now, through: now.addingTimeInterval(400 * 86_400), limit: 10)
        }
        _ = TimerMath.clock(TimerMath.totalDuration(of: envelope.timers[0].kind) ?? 0)
    }

    @Test func aWeekdayCountedBackFromTheEndSurvivesARestore() throws {
        let rule = RecurrenceRule(.months(interval: 1, on: .weekday(.monday, ordinal: -2)))
        let spec = ReminderSpec(title: "Bins", trigger: .time(TimeTrigger(start: LocalDateTime(year: 2026, month: 6, day: 22, hour: 9), recurrence: rule)))
        let envelope = BackupEnvelope(kind: .backup, exportedAt: Date(timeIntervalSince1970: 0), appVersion: "1.0", categories: [], reminders: [spec], timers: [], occurrenceStates: [])
        let restored = try BackupCodec.decode(try BackupCodec.encode(envelope))
        #expect(restored.reminders.first?.trigger == spec.trigger)
    }
}
