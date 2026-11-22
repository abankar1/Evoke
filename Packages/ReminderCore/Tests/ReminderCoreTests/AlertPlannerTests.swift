import Foundation
import Testing
@testable import ReminderCore

/// All plans run at 08:00 on Tuesday 2026-10-27 in New York unless a test says otherwise.
struct AlertPlannerTests {
    let now = at(2026, 10, 27, 8, 0)
    let today = local(2026, 10, 27, 9, 0)

    func reminder(
        _ title: String = "Take pills", id: UUID = UUID(), start: LocalDateTime? = nil, rule: RecurrenceRule? = nil,
        style: AlertStyle = .notification, preAlarms: [Int] = [], nag: Nag? = nil, dayMinder: DayMinder? = nil
    ) -> ReminderSpec {
        ReminderSpec(
            id: id, title: title,
            trigger: .time(TimeTrigger(
                start: start ?? today, recurrence: rule, preAlarmMinutes: preAlarms, nag: nag, dayMinder: dayMinder)),
            alertStyle: style, createdAt: now)
    }

    func plan(
        _ reminders: [ReminderSpec], states: [OccurrenceState] = [], timers: [TimerEntry] = [], at planTime: Date? = nil,
        budget: PlannerBudget = PlannerBudget(), alarms: Bool = true
    ) -> PlanResult {
        AlertPlanner.plan(PlannerInput(
            reminders: reminders, occurrenceStates: states, timers: timers, now: planTime ?? now, calendar: newYork,
            budget: budget, alarmsAvailable: alarms))
    }

    func isRepeating(_ alert: PlannedAlert) -> Bool {
        if case .repeating = alert.trigger { return true }
        return false
    }

    // MARK: Basics

    @Test func aOneOffPlansOneAlert() throws {
        let result = plan([reminder()])
        #expect(result.alerts.count == 1)
        let alert = try #require(result.alerts.first)
        #expect(alert.kind == .main)
        #expect(alert.trigger == .once(at(2026, 10, 27)))
        #expect(alert.delivery == .notification)
        #expect(alert.title == "Take pills")
        #expect(result.droppedCount == 0)
        #expect(!result.isTruncated)
    }

    @Test func pastOneOffsAndCompletedRemindersPlanNothing() {
        #expect(plan([reminder()], at: at(2026, 10, 27, 9, 1)).alerts.isEmpty)
        var finished = reminder()
        finished.isCompleted = true
        #expect(plan([finished]).alerts.isEmpty)
        #expect(plan([ReminderSpec(title: "No alert")]).alerts.isEmpty)
    }

    @Test func notesPreviewBecomesTheBody() {
        var withNotes = reminder()
        withNotes.notes = "\n- [ ] With food\n- [ ] With water"
        #expect(plan([withNotes]).alerts.first?.body == "With food")
    }

    // MARK: Stable identity

    @Test func idsAreDeterministicAndFollowContent() throws {
        let id = UUID()
        let first = try #require(plan([reminder(id: id)]).alerts.first?.id)
        #expect(plan([reminder(id: id)]).alerts.first?.id == first)
        #expect(plan([reminder("Take vitamins", id: id)]).alerts.first?.id != first)
        #expect(plan([reminder(id: id, start: local(2026, 10, 27, 9, 30))]).alerts.first?.id != first)
        #expect(plan([reminder(id: id, style: .alarm)]).alerts.first?.id != first)
        #expect(Array(first.uuidString)[14] == "5")
    }

    @Test func idsDoNotDependOnPlanningTime() {
        let id = UUID()
        let early = plan([reminder(id: id)], at: at(2026, 10, 27, 7, 0)).alerts.map(\.id)
        let late = plan([reminder(id: id)], at: at(2026, 10, 27, 8, 30)).alerts.map(\.id)
        #expect(early == late)
    }

    @Test func aFallbackGetsANewID() {
        let id = UUID()
        let asAlarm = plan([reminder(id: id, style: .alarm)]).alerts.map(\.id)
        var noAlarms = PlannerBudget()
        noAlarms.alarms = 0
        let asNotification = plan([reminder(id: id, style: .alarm)], budget: noAlarms).alerts.map(\.id)
        #expect(asAlarm != asNotification)
    }

    // MARK: Pre-alarms

    @Test func preAlarmsComeBeforeTheMainAlert() {
        let result = plan([reminder(preAlarms: [15, 30])])
        #expect(result.alerts.map(\.kind) == [.preAlarm, .preAlarm, .main])
        #expect(result.alerts.compactMap(\.nextFireDate) == [
            at(2026, 10, 27, 8, 30), at(2026, 10, 27, 8, 45), at(2026, 10, 27, 9, 0),
        ])
        #expect(result.alerts.first?.body == "Coming up in 30 min")
    }

    @Test func pastPreAlarmsAreSkipped() {
        #expect(plan([reminder(preAlarms: [120, 15])]).alerts.map(\.kind) == [.preAlarm, .main])
    }

    // MARK: Nag-Me

    @Test func nagsRepeatUntilTheMaximumDuration() {
        let result = plan([reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 3))])
        #expect(result.alerts.map(\.kind) == [.main, .nag, .nag, .nag])
        #expect(result.alerts.compactMap(\.nextFireDate).last == at(2026, 10, 27, 9, 3))
        #expect(result.alerts.allSatisfy { $0.isNagging })
        #expect(result.alerts.last?.body == "Nag 3 of 3. Mark it done to stop.")
    }

    @Test func doneStopsWhatIsLeftOfTheNags() {
        let nagging = reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 3))
        let halfway = at(2026, 10, 27, 9, 1)
        #expect(plan([nagging], at: halfway).alerts.count == 2)
        let done = OccurrenceState(reminderID: nagging.id, occurrence: today, doneAt: halfway)
        #expect(plan([nagging], states: [done], at: halfway).alerts.isEmpty)
    }

    @Test func snoozingMovesTheNagsInsideTheSameWindow() {
        let nagging = reminder(nag: Nag(intervalMinutes: 5, maxDurationMinutes: 30))
        let snoozed = OccurrenceState(
            reminderID: nagging.id, occurrence: today, snoozedUntil: at(2026, 10, 27, 9, 10), snoozeCount: 1)
        let result = plan([nagging], states: [snoozed], at: at(2026, 10, 27, 9, 5))
        #expect(result.alerts.map(\.kind) == [.snooze, .nag, .nag, .nag, .nag])
        #expect(result.alerts.compactMap(\.nextFireDate) == [
            at(2026, 10, 27, 9, 10), at(2026, 10, 27, 9, 15), at(2026, 10, 27, 9, 20),
            at(2026, 10, 27, 9, 25), at(2026, 10, 27, 9, 30),
        ])
    }

    @Test func aSnoozePastTheWindowEndsTheNagging() {
        let nagging = reminder(nag: Nag(intervalMinutes: 5, maxDurationMinutes: 15))
        let snoozed = OccurrenceState(reminderID: nagging.id, occurrence: today, snoozedUntil: at(2026, 10, 27, 10, 0))
        let result = plan([nagging], states: [snoozed], at: at(2026, 10, 27, 9, 5))
        #expect(result.alerts.map(\.kind) == [.snooze])
    }

    @Test func alarmNagsAreSpacedOutAndCapped() {
        let nagging = reminder(style: .alarm, nag: Nag(intervalMinutes: 1, maxDurationMinutes: 10))
        let spaced = plan([nagging])
        #expect(spaced.alerts.filter { $0.kind == .nag }.count == 5)
        #expect(spaced.alerts.compactMap(\.nextFireDate).dropFirst().first == at(2026, 10, 27, 9, 2))
        #expect(spaced.alerts.allSatisfy { $0.delivery == .alarm })

        var budget = PlannerBudget()
        budget.alarmNagsPerOccurrence = 3
        #expect(plan([nagging], budget: budget).alerts.filter { $0.kind == .nag }.count == 3)
    }

    @Test func aLongNagCarriesOnWhenReplanned() {
        let nagging = reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 120))
        let result = plan([nagging], at: at(2026, 10, 27, 10, 30))
        let nags = result.alerts.filter { $0.kind == .nag }
        #expect(nags.count == 30)
        #expect(nags.first?.nextFireDate == at(2026, 10, 27, 10, 31))
        #expect(nags.first?.body == "Nag 91 of 120. Mark it done to stop.")
        #expect(nags.last?.body == "Nag 120 of 120. Mark it done to stop.")
        #expect(!result.isTruncated)
    }

    @Test func aNagTooLongForTheSystemAsksForTheAppWhereItRunsOut() {
        let nagging = reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 120))
        let result = plan([nagging], at: at(2026, 10, 27, 9, 30))
        #expect(result.isTruncated)
        #expect(result.alerts.filter { $0.kind == .nag }.count == 57)
        #expect(result.alerts.last?.kind == .sentinel)
        #expect(result.alerts.last?.nextFireDate == at(2026, 10, 27, 10, 28))
    }

    @Test func replanningALongNagKeepsWhatIsAlreadyQueued() {
        let nagging = reminder(nag: Nag(intervalMinutes: 1, maxDurationMinutes: 120))
        func nags(at time: Date) -> Set<UUID> {
            Set(plan([nagging], at: time).alerts.filter { $0.kind == .nag }.map(\.id))
        }
        #expect(nags(at: at(2026, 10, 27, 9, 30)).intersection(nags(at: at(2026, 10, 27, 9, 40))).count == 47)
    }

    @Test func theLimitShownOnTheNagScreenIsWhatThePlanDelivers() {
        let nag = Nag(intervalMinutes: 1, maxDurationMinutes: 120)
        let budget = PlannerBudget()
        #expect(plan([reminder(nag: nag)]).alerts.filter { $0.kind == .nag }.count == budget.nagsHeldAhead(asAlarm: false))
        #expect(plan([reminder(style: .alarm, nag: nag)]).alerts.filter { $0.kind == .nag }.count == budget.nagsHeldAhead(asAlarm: true))
    }

    @Test func alarmNagsCarryOnWhenReplanned() {
        let nagging = reminder(style: .alarm, nag: Nag(intervalMinutes: 2, maxDurationMinutes: 60))
        let nags = plan([nagging], at: at(2026, 10, 27, 9, 30)).alerts.filter { $0.kind == .nag }
        #expect(nags.count == 15)
        #expect(nags.first?.nextFireDate == at(2026, 10, 27, 9, 32))
        #expect(nags.first?.body == "Nag 16 of 30. Mark it done to stop.")
        #expect(nags.allSatisfy { $0.delivery == .alarm })
    }

    @Test func nagsOfADailyReminderSitOnTopOfOneRepeatingAlert() {
        let nagging = reminder(
            start: local(2026, 10, 1), rule: .daily, nag: Nag(intervalMinutes: 5, maxDurationMinutes: 15))
        var budget = PlannerBudget()
        budget.occurrencesPerReminder = 2
        let result = plan([nagging], budget: budget)
        #expect(result.alerts.filter(isRepeating).count == 1)
        #expect(result.alerts.filter { $0.kind == .nag }.count == 6)
    }

    @Test func theNextOccurrenceTakesOverFromNags() {
        let nagging = reminder(
            rule: RecurrenceRule(.minutes(interval: 30)), nag: Nag(intervalMinutes: 10, maxDurationMinutes: 60))
        var budget = PlannerBudget()
        budget.occurrencesPerReminder = 2
        let alerts = plan([nagging], budget: budget).alerts
        #expect(alerts.prefix(4).map(\.kind) == [.main, .nag, .nag, .main])
        #expect(alerts.prefix(4).compactMap(\.nextFireDate) == [
            at(2026, 10, 27, 9, 0), at(2026, 10, 27, 9, 10), at(2026, 10, 27, 9, 20), at(2026, 10, 27, 9, 30),
        ])
        let dates = alerts.compactMap(\.nextFireDate)
        #expect(Set(dates).count == dates.count, "Nothing should fire twice at the same moment")
    }

    @Test func aMovedOccurrenceStillGivesWayToTheNextOnceItsOldTimeHasGone() {
        let daily = reminder(start: local(2026, 10, 1), rule: .daily, nag: Nag(intervalMinutes: 30, maxDurationMinutes: 60))
        let moved = OccurrenceState(reminderID: daily.id, occurrence: today, movedTo: at(2026, 10, 28, 8, 30))
        func movedAlerts(at time: Date) -> [Date] {
            plan([daily], states: [moved], at: time).alerts.filter { $0.occurrence == today }.compactMap(\.nextFireDate)
        }
        // Its nags would land on tomorrow's own alerts, so there are none, before and after 09:00 today.
        #expect(movedAlerts(at: now) == [at(2026, 10, 28, 8, 30)])
        #expect(movedAlerts(at: at(2026, 10, 27, 10, 1)) == [at(2026, 10, 28, 8, 30)])
        let dates = plan([daily], states: [moved], at: at(2026, 10, 27, 10, 1)).alerts.compactMap(\.nextFireDate)
        #expect(Set(dates).count == dates.count, "Nothing should fire twice at the same moment")
    }

    @Test func aSnoozeThatOutlivesItsOccurrenceStillGivesWayToTheNext() {
        let hourly = reminder(
            start: local(2026, 10, 27, 0, 0), rule: RecurrenceRule(.hours(interval: 1)),
            nag: Nag(intervalMinutes: 10, maxDurationMinutes: 120))
        let eight = local(2026, 10, 27, 8, 0)
        let snoozed = OccurrenceState(
            reminderID: hourly.id, occurrence: eight, snoozedUntil: at(2026, 10, 27, 9, 5), snoozeCount: 1)
        var budget = PlannerBudget()
        budget.occurrencesPerReminder = 3
        for time in [at(2026, 10, 27, 8, 55), at(2026, 10, 27, 9, 1)] {
            let alerts = plan([hourly], states: [snoozed], at: time, budget: budget).alerts
            #expect(alerts.filter { $0.occurrence == eight }.map(\.kind) == [.snooze])
        }
    }

    @Test func dayMinderSlotsGiveWayToTheNextOccurrence() {
        let everyTwoHours = reminder(
            rule: RecurrenceRule(.hours(interval: 2)), dayMinder: DayMinder(everyMinutes: 60, durationMinutes: 240))
        var budget = PlannerBudget()
        budget.occurrencesPerReminder = 3
        let alerts = plan([everyTwoHours], budget: budget).alerts
        #expect(alerts.compactMap(\.nextFireDate) == (9...17).map { at(2026, 10, 27, $0) })
        #expect(alerts.map(\.kind) == [.main, .dayMinder, .main, .dayMinder, .main] + Array(repeating: .dayMinder, count: 4))
    }

    @Test func aFrequentReminderWithALongNagStillPlansWhatIsAhead() {
        // More occurrences fall inside the nag window than the planner keeps per reminder.
        let nagging = reminder(
            start: local(2026, 10, 20), rule: RecurrenceRule(.minutes(interval: 15)),
            nag: Nag(intervalMinutes: 5, maxDurationMinutes: 1_440))
        let result = plan([nagging])
        #expect(result.alerts.first?.nextFireDate == at(2026, 10, 27, 8, 5))
        #expect(result.alerts.contains { $0.kind == .main && $0.nextFireDate == at(2026, 10, 27, 8, 15) })
    }

    @Test func aReminderFarAheadIsStillPlanned() {
        #expect(plan([reminder(start: local(2031, 1, 1))]).alerts.first?.nextFireDate == at(2031, 1, 1))
        let everyFiveYears = reminder(start: local(2025, 1, 1), rule: RecurrenceRule(.years(interval: 5)))
        #expect(plan([everyFiveYears]).alerts.first?.nextFireDate == at(2030, 1, 1))
    }

    // MARK: Snoozes

    @Test func snoozingAOneOffAfterItFired() {
        let oneOff = reminder()
        let snoozed = OccurrenceState(
            reminderID: oneOff.id, occurrence: today, snoozedUntil: at(2026, 10, 27, 9, 30), snoozeCount: 1)
        let result = plan([oneOff], states: [snoozed], at: at(2026, 10, 27, 9, 5))
        #expect(result.alerts.map(\.kind) == [.snooze])
        #expect(result.alerts.first?.occurrence == today)
    }

    @Test func aSnoozeOutlivesItsOccurrence() {
        let daily = reminder(start: local(2026, 10, 1), rule: .daily)
        let snoozed = OccurrenceState(
            reminderID: daily.id, occurrence: local(2026, 10, 24), snoozedUntil: at(2026, 10, 27, 12, 0), snoozeCount: 3)
        let snoozes = plan([daily], states: [snoozed]).alerts.filter { $0.kind == .snooze }
        #expect(snoozes.map(\.nextFireDate) == [at(2026, 10, 27, 12, 0)])
        #expect(snoozes.first?.occurrence == local(2026, 10, 24))
    }

    @Test func anExpiredSnoozeIsIgnored() {
        let oneOff = reminder()
        let snoozed = OccurrenceState(reminderID: oneOff.id, occurrence: today, snoozedUntil: at(2026, 10, 27, 7, 0))
        #expect(plan([oneOff], states: [snoozed]).alerts.map(\.kind) == [.main])
    }

    // MARK: DayMinders

    @Test func dayMinderSlotsMatchTheExample() {
        #expect(DayMinder(everyMinutes: 45, durationMinutes: 480).slotOffsets == [
            0, 45, 90, 135, 180, 225, 270, 315, 360, 405, 450,
        ])
    }

    @Test func dayMinderSlotsAreBounded() {
        #expect(DayMinder(everyMinutes: 1, durationMinutes: 100).slotOffsets.prefix(2) == [0, 5])
        #expect(DayMinder(everyMinutes: 5, durationMinutes: 1_439).slotOffsets.count == DayMinder.maximumAlerts)
    }

    @Test func aRunningDailyDayMinderIsAllRepeatingAlerts() {
        let result = plan([reminder(
            start: local(2026, 10, 26), rule: .daily, dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))])
        #expect(result.alerts.count == 11)
        #expect(result.alerts.allSatisfy(isRepeating))
        #expect(result.notificationRequestCount == 11)
        #expect(result.alerts.first?.body == "DayMinder 1 of 11")
        #expect(result.alerts.last?.trigger == .repeating(.weekly(.everyDay, hour: 16, minute: 30)))
    }

    @Test func dayMinderAlarmsAreOneWeeklyAlarmPerSlot() {
        let result = plan([reminder(
            start: local(2026, 10, 26), rule: .weekdays, style: .alarm,
            dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))])
        #expect(result.alarmCount == 11)
        #expect(result.alerts.first?.trigger == .repeating(.weekly(.weekdays, hour: 9, minute: 0)))
        #expect(result.alerts.first?.isNagging == true)
    }

    @Test func aDayMinderIgnoresNag() {
        let result = plan([reminder(
            nag: Nag(intervalMinutes: 1, maxDurationMinutes: 60), dayMinder: DayMinder(everyMinutes: 60, durationMinutes: 120))])
        #expect(result.alerts.map(\.kind) == [.main, .dayMinder, .dayMinder])
    }

    @Test func aDayMinderThatCrossesMidnightShiftsItsWeekdays() {
        let result = plan([reminder(
            start: local(2026, 10, 5, 23, 0), rule: RecurrenceRule(.weeks(interval: 1, on: [.monday, .saturday])),
            dayMinder: DayMinder(everyMinutes: 120, durationMinutes: 120))])
        #expect(result.alerts.map(\.trigger).contains(.repeating(.weekly([.tuesday, .sunday], hour: 1, minute: 0))))
    }

    @Test func aDayMinderStartingTomorrowDoesNotFireToday() {
        let result = plan([reminder(
            start: local(2026, 10, 28), rule: .daily, dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))])
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.first?.nextFireDate == at(2026, 10, 28))
    }

    @Test func doneForTheDayStopsTheRemainingSlots() {
        let minder = reminder(
            start: local(2026, 10, 1), rule: .daily, dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))
        let midMorning = at(2026, 10, 27, 10, 0)
        let done = OccurrenceState(reminderID: minder.id, occurrence: today, doneAt: midMorning)
        let result = plan([minder], states: [done], at: midMorning)
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.first?.nextFireDate == at(2026, 10, 28))
    }

    @Test func slotsInAnOccurrenceUnderWayStillFire() {
        let oneDay = reminder(dayMinder: DayMinder(everyMinutes: 60, durationMinutes: 180))
        let result = plan([oneDay], at: at(2026, 10, 27, 10, 30))
        #expect(result.alerts.compactMap(\.nextFireDate) == [at(2026, 10, 27, 11, 0), at(2026, 10, 27, 12, 0)])
    }

    // MARK: Repeating triggers

    @Test func aRunningDailySeriesIsOneRepeatingRequest() {
        let result = plan([reminder(start: local(2026, 10, 1), rule: .daily)])
        #expect(result.alerts.count == 1)
        #expect(result.alerts.first?.trigger == .repeating(.weekly(.everyDay, hour: 9, minute: 0)))
        #expect(result.alerts.first?.nextFireDate == at(2026, 10, 27))
        #expect(result.notificationRequestCount == 1)
    }

    @Test func aWeeklyPatternTakesOneRequestPerDay() throws {
        let rule = RecurrenceRule(.weeks(interval: 1, on: [.monday, .wednesday]))
        let result = plan([reminder(start: local(2026, 10, 5), rule: rule)])
        let alert = try #require(result.alerts.first)
        #expect(alert.notificationRequestIDs.count == 2)
        #expect(alert.notificationRequestIDs.allSatisfy { $0.hasPrefix(alert.id.uuidString) })
        #expect(Set(alert.notificationRequestIDs).count == 2)
        #expect(alert.nextFireDate == at(2026, 10, 28))
        #expect(result.notificationRequestCount == 2)
    }

    @Test func aSeriesStartingLaterUsesOneShots() {
        let result = plan([reminder(start: local(2026, 11, 2), rule: .daily)])
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.first?.trigger == .once(at(2026, 11, 2)))
    }

    @Test func aSeriesStartingAtTheNextMatchCanRepeat() {
        let result = plan([reminder(start: today, rule: .daily)])
        #expect(result.alerts.first.map(isRepeating) == true)
    }

    @Test func aMovedReminderAlertsOnlyAtItsNewTimeWithItsPreAlarms() {
        let spec = reminder(start: today, preAlarms: [15])
        let later = OccurrenceState(reminderID: spec.id, occurrence: today, movedTo: at(2026, 10, 27, 10))
        #expect(plan([spec], states: [later]).alerts.map(\.trigger) == [.once(at(2026, 10, 27, 9, 45)), .once(at(2026, 10, 27, 10))])
        let earlier = OccurrenceState(reminderID: spec.id, occurrence: today, movedTo: at(2026, 10, 27, 8, 30))
        #expect(plan([spec], states: [earlier]).alerts.map(\.trigger) == [.once(at(2026, 10, 27, 8, 15)), .once(at(2026, 10, 27, 8, 30))])
    }

    @Test func movingOneDayOfADailyReminderLeavesTheOthersAlone() {
        let daily = reminder(start: local(2026, 10, 20), rule: .daily)
        let moved = OccurrenceState(reminderID: daily.id, occurrence: today, movedTo: at(2026, 10, 27, 10))
        let result = plan([daily], states: [moved])
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.first?.trigger == .once(at(2026, 10, 27, 10)))
        #expect(result.alerts.dropFirst().first?.trigger == .once(at(2026, 10, 28)))
    }

    @Test func aMovedDailyReminderKeepsItsNewAlertOnceItsOldTimeHasGone() {
        let daily = reminder(start: local(2026, 10, 20), rule: .daily)
        let moved = OccurrenceState(reminderID: daily.id, occurrence: today, movedTo: at(2026, 10, 27, 10))
        let result = plan([daily], states: [moved], at: at(2026, 10, 27, 9, 30))
        #expect(result.alerts.first?.trigger == .once(at(2026, 10, 27, 10)))
        #expect(!result.alerts.contains(where: isRepeating))
    }

    @Test func aMovedNagStartsAtItsNewTime() {
        let spec = reminder(start: local(2026, 10, 26, 9), nag: Nag(intervalMinutes: 30, maxDurationMinutes: 60))
        // Moved from yesterday to later today, after its old window had long gone.
        let moved = OccurrenceState(reminderID: spec.id, occurrence: local(2026, 10, 26, 9), movedTo: at(2026, 10, 27, 10))
        #expect(plan([spec], states: [moved]).alerts.map(\.trigger)
            == [at(2026, 10, 27, 10), at(2026, 10, 27, 10, 30), at(2026, 10, 27, 11)].map { .once($0) })
    }

    @Test func doneInAdvanceSkipsThatOccurrence() {
        let daily = reminder(start: local(2026, 10, 20), rule: .daily)
        let done = OccurrenceState(reminderID: daily.id, occurrence: today, doneAt: now)
        let result = plan([daily], states: [done])
        #expect(result.alerts.first?.trigger == .once(at(2026, 10, 28)))
    }

    @Test func doneFurtherAheadStillRulesOutARepeatingAlert() {
        let daily = reminder(start: local(2026, 10, 1), rule: .daily)
        let done = OccurrenceState(reminderID: daily.id, occurrence: local(2026, 10, 29), doneAt: now)
        let result = plan([daily], states: [done])
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.prefix(3).map(\.trigger) == [at(2026, 10, 27), at(2026, 10, 28), at(2026, 10, 30)].map { .once($0) })
        // A state left over from an old schedule, on a day and time the reminder no longer has, changes nothing.
        let stale = OccurrenceState(reminderID: daily.id, occurrence: local(2026, 10, 29, 10, 0), doneAt: now)
        #expect(plan([daily], states: [stale]).alerts.first.map(isRepeating) == true)
    }

    @Test func seriesWithAnEndUseOneShots() {
        let rule = RecurrenceRule(.days(interval: 1), end: .afterOccurrences(40))
        let result = plan([reminder(start: local(2026, 10, 20), rule: rule)])
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.count == 33)
    }

    @Test func everyOtherDayUsesOneShots() {
        let result = plan([reminder(start: local(2026, 10, 1), rule: RecurrenceRule(.days(interval: 2)))])
        #expect(!result.alerts.contains(where: isRepeating))
    }

    @Test func monthlyPatternsNeedADayEveryMonthHas() {
        let on15 = RecurrenceRule(.months(interval: 1, on: .day(15)))
        #expect(plan([reminder(start: local(2026, 1, 15), rule: on15)]).alerts.first?.trigger
            == .repeating(.monthly(day: 15, hour: 9, minute: 0)))
        let on31 = RecurrenceRule(.months(interval: 1, on: .day(31)))
        #expect(plan([reminder(start: local(2026, 1, 31), rule: on31)]).alerts.first?.trigger == .once(at(2026, 10, 31)))
    }

    @Test func yearlyPatterns() {
        #expect(plan([reminder(start: local(2025, 12, 25), rule: .yearly)]).alerts.first?.trigger
            == .repeating(.yearly(month: 12, day: 25, hour: 9, minute: 0)))
        #expect(plan([reminder(start: local(2024, 2, 29), rule: .yearly)]).alerts.first?.trigger
            == .once(at(2027, 2, 28)))
    }

    @Test func alarmsOnlyRepeatWeekly() {
        let on15 = RecurrenceRule(.months(interval: 1, on: .day(15)))
        #expect(plan([reminder(start: local(2026, 1, 15), rule: on15, style: .alarm)]).alerts.first?.trigger
            == .once(at(2026, 11, 15)))
        #expect(plan([reminder(start: local(2026, 10, 1), rule: .daily, style: .alarm)]).alerts.first?.trigger
            == .repeating(.weekly(.everyDay, hour: 9, minute: 0)))
    }

    @Test func aPinnedTimeZoneRulesOutRepeatingAndResolvesInThatZone() {
        let pinned = ReminderSpec(
            title: "Call London",
            trigger: .time(TimeTrigger(start: local(2026, 10, 1), timeZoneID: "Europe/London", recurrence: .daily)))
        let result = plan([pinned], at: at(2026, 10, 27, 1, 0))
        #expect(!result.alerts.contains(where: isRepeating))
        #expect(result.alerts.first?.nextFireDate == utc("2026-10-27T09:00:00Z"))
    }

    // MARK: Delivery and budgets

    @Test func alarmStyleUsesAlarmKit() {
        let result = plan([reminder(style: .alarm)])
        #expect(result.alerts.first?.delivery == .alarm)
        #expect(result.alarmCount == 1)
        #expect(result.notificationRequestCount == 0)
        #expect(result.alarmFallbackCount == 0)
    }

    @Test func deniedAlarmsFallBackToNotifications() {
        let result = plan([reminder(style: .alarm, preAlarms: [15])], alarms: false)
        #expect(result.alerts.allSatisfy { $0.delivery == .notification })
        #expect(result.alarmFallbackCount == 2)
        #expect(result.alarmCount == 0)
    }

    @Test func deniedAlarmsCanStillUseMonthlyRepeats() {
        let on15 = RecurrenceRule(.months(interval: 1, on: .day(15)))
        let result = plan([reminder(start: local(2026, 1, 15), rule: on15, style: .alarm)], alarms: false)
        #expect(result.alerts.first?.trigger == .repeating(.monthly(day: 15, hour: 9, minute: 0)))
    }

    @Test func alarmsPastTheBudgetBecomeNotifications() {
        let reminders = (0..<5).map { reminder("Alarm \($0)", start: local(2026, 10, 27, 9, $0), style: .alarm) }
        var budget = PlannerBudget()
        budget.alarms = 2
        let result = plan(reminders, budget: budget)
        #expect(result.alarmCount == 2)
        #expect(result.notificationRequestCount == 3)
        #expect(result.alarmFallbackCount == 3)
        // The soonest ones keep ringing.
        #expect(result.alerts.prefix(2).allSatisfy { $0.delivery == .alarm })
    }

    @Test func aFullBudgetKeepsTheSoonestAndAddsASentinel() {
        let reminders = (0..<100).map { reminder("R\($0)", start: local(2026, 10, 27, 9, 0).adding(minutes: $0)) }
        var budget = PlannerBudget()
        budget.notifications = 10
        let result = plan(reminders, budget: budget)
        #expect(result.alerts.count == 10)
        #expect(result.alerts.last?.kind == .sentinel)
        #expect(result.alerts.last?.nextFireDate == at(2026, 10, 27, 9, 9))
        #expect(result.alerts.last?.title == "Open Nudge")
        #expect(result.droppedCount == 91)
        #expect(result.isTruncated)
        #expect(result.notificationRequestCount == 10)
    }

    @Test func exactlyFullNeedsNoSentinel() {
        let reminders = (0..<10).map { reminder("R\($0)", start: local(2026, 10, 27, 9, $0)) }
        var budget = PlannerBudget()
        budget.notifications = 10
        let result = plan(reminders, budget: budget)
        #expect(result.alerts.count == 10)
        #expect(!result.alerts.contains { $0.kind == .sentinel })
        #expect(!result.isTruncated)
    }

    @Test func repeatingAlertsTakePriorityOverOneShots() {
        var budget = PlannerBudget()
        budget.notifications = 3
        let oneShots = (0..<5).map { reminder("Soon \($0)", start: local(2026, 10, 27, 8, 30 + $0)) }
        let daily = reminder("Daily", start: local(2026, 10, 1, 20, 0), rule: .daily)
        let result = plan(oneShots + [daily], budget: budget)
        #expect(result.alerts.contains(where: isRepeating))
        #expect(result.alerts.contains { $0.kind == .sentinel })
    }

    @Test func aRepeatingAlertThatDoesNotFitFallsBackToOneShots() throws {
        // The usual DayMinder on weekdays takes 55 requests, so another weekday reminder pushes its last slot out.
        let minder = reminder(
            "Stretch", start: local(2026, 10, 26), rule: .weekdays, dayMinder: DayMinder(everyMinutes: 45, durationMinutes: 480))
        let early = reminder("Coffee", start: local(2026, 10, 26, 8, 30), rule: .weekdays)
        let result = plan([minder, early])
        #expect(result.notificationRequestCount <= 58)
        #expect(result.alerts.contains { $0.trigger == .once(at(2026, 10, 27, 16, 30)) && $0.kind == .dayMinder })
        let sentinel = try #require(result.alerts.first { $0.kind == .sentinel })
        #expect(sentinel.nextFireDate == at(2026, 10, 29, 16, 30))
    }

    @Test func slotsLeftOverByAPatternTooBigToFitAreStillUsed() throws {
        // Every 30 minutes for 8 hours on weekdays: 17 slots at 5 requests each, far more than iOS holds.
        let minder = reminder(
            start: local(2026, 10, 26), rule: .weekdays, dayMinder: DayMinder(everyMinutes: 30, durationMinutes: 480))
        let result = plan([minder])
        #expect(result.notificationRequestCount == 58)
        #expect(result.isTruncated)
        // Whatever doesn't make it as a repeating alert comes as a one-shot, until the sentinel asks for the app.
        let sentinel = try #require(result.alerts.first { $0.kind == .sentinel }?.nextFireDate)
        let timed = Set(result.alerts.compactMap(\.nextFireDate))
        for slot in DayMinder(everyMinutes: 30, durationMinutes: 480).slotOffsets {
            let date = local(2026, 10, 27).adding(minutes: slot).date(in: newYork)
            #expect(timed.contains(date) || sentinel <= date)
        }
    }

    @Test func aFullSetOfRepeatingAlertsStillLeavesRoomForTheSentinel() throws {
        let minder = reminder(
            "Move", start: local(2026, 10, 26, 8, 0), rule: .weekdays, dayMinder: DayMinder(everyMinutes: 60, durationMinutes: 600))
        let evenings = [20, 21, 22].map { reminder("Evening \($0)", start: local(2026, 10, 1, $0, 0), rule: .daily) }
        let fullUp = plan([minder] + evenings, at: at(2026, 10, 27, 7, 0))
        #expect(fullUp.notificationRequestCount == 58)
        #expect(!fullUp.isTruncated)

        // The two evening reminders due last give way, so the dentist and the sentinel both fit before they fire.
        let oneOff = reminder("Dentist", start: local(2026, 10, 27, 15, 0))
        let result = plan([minder] + evenings + [oneOff], at: at(2026, 10, 27, 7, 0))
        #expect(result.notificationRequestCount == 58)
        #expect(result.alerts.contains { $0.title == "Dentist" && $0.nextFireDate == at(2026, 10, 27, 15, 0) })
        #expect(result.alerts.filter(isRepeating).count == 12)
        let sentinel = try #require(result.alerts.first { $0.kind == .sentinel })
        #expect(sentinel.nextFireDate == at(2026, 10, 27, 21, 0))
        #expect(result.isTruncated)
    }

    @Test func aOneOffFarAheadDoesNotPushOutAWorkingRepeatingAlert() throws {
        // Hourly on weekdays from 08:00 to 18:00 takes 55 requests, and three evening reminders the last three.
        let minder = reminder(
            "Move", start: local(2026, 10, 26, 8, 0), rule: .weekdays, dayMinder: DayMinder(everyMinutes: 60, durationMinutes: 600))
        let evenings = [20, 21, 22].map { reminder("Evening \($0)", start: local(2026, 10, 1, $0, 0), rule: .daily) }
        let lateEvening = at(2026, 10, 27, 22, 30)

        // Months away: everything repeating stays, rather than 22:00 turning into "Open Nudge" every day.
        let farOff = reminder("Passport", start: local(2027, 3, 15, 15, 0))
        let kept = plan([minder] + evenings + [farOff], at: lateEvening)
        #expect(kept.alerts.count == 14)
        #expect(kept.alerts.allSatisfy(isRepeating))
        #expect(kept.notificationRequestCount == 58)
        #expect(kept.droppedCount == 1)

        // Tomorrow: it comes before the evening reminders next fire, so they make room for it.
        let tomorrow = reminder("Dentist", start: local(2026, 10, 28, 15, 0))
        let result = plan([minder] + evenings + [tomorrow], at: lateEvening)
        #expect(result.notificationRequestCount == 58)
        #expect(result.alerts.contains { $0.title == "Dentist" && $0.nextFireDate == at(2026, 10, 28, 15, 0) })
        #expect(result.alerts.contains { $0.title == "Evening 20" && isRepeating($0) })
        let sentinel = try #require(result.alerts.first { $0.kind == .sentinel })
        #expect(sentinel.nextFireDate == at(2026, 10, 28, 21, 0))
    }

    @Test func manyLongDayMindersPlanQuickly() {
        // 48 slots a day each, nearly all of them turned down for want of room.
        let minders = (0..<20).map {
            reminder("Minder \($0)", start: local(2026, 10, 1, 6, $0), rule: .daily,
                     dayMinder: DayMinder(everyMinutes: 15, durationMinutes: 720))
        }
        _ = plan(minders)
        var result: PlanResult?
        let elapsed = ContinuousClock().measure { result = plan(minders) }
        #expect(elapsed < .milliseconds(100))
        #expect(result?.notificationRequestCount == 58)
        #expect(result?.isTruncated == true)
    }

    @Test func aLongPlanStaysWithinIOSLimits() {
        let reminders = (0..<40).map {
            reminder("R\($0)", start: local(2026, 10, 20, 9, $0), rule: RecurrenceRule(.days(interval: 2)),
                     preAlarms: [10], nag: Nag(intervalMinutes: 1, maxDurationMinutes: 60))
        }
        let result = plan(reminders)
        #expect(result.notificationRequestCount <= 58)
        #expect(result.isTruncated)
        let dates = result.alerts.compactMap(\.nextFireDate)
        #expect(dates == dates.sorted())
    }

    @Test func locationRegionsAreCappedAndOnlyEverNotifications() {
        let reminders = (0..<25).map { index in
            ReminderSpec(
                title: "Place \(index)",
                trigger: .location(LocationTrigger(latitude: 40.7, longitude: -74, radius: 150, placeName: "Shop \(index)")),
                alertStyle: .alarm)
        }
        let result = plan(reminders)
        #expect(result.alerts.count == 20)
        #expect(result.droppedCount == 5)
        #expect(result.alerts.allSatisfy { $0.delivery == .notification })
        #expect(result.alarmFallbackCount == 25)
        #expect(Set(result.alerts.map(\.body)) == Set((0..<20).map { "Arriving at Shop \($0)" }))
    }

    @Test func locationAlertsSortAfterTimedOnes() {
        let place = ReminderSpec(
            title: "Buy milk",
            trigger: .location(LocationTrigger(
                latitude: 40.7, longitude: -74, radius: 150, placeName: "Shop", onArrive: false, onLeave: true)))
        let result = plan([place, reminder()])
        #expect(result.alerts.first?.kind == .main)
        #expect(result.alerts.first?.nextFireDate != nil)
        #expect(result.alerts.last?.body == "Leaving Shop")
    }

    // MARK: Timers

    /// Timers plan with no notification limit, which once overflowed when the planner added a slot for the sentinel.
    @Test func anUnlimitedBudgetDoesNotOverflow() {
        let queue = TimerSpec(title: "Workout", kind: .queue(steps: [TimerStep(duration: 30), TimerStep(duration: 60)]))
        let nagging = reminder(start: local(2026, 10, 27, 7, 30), nag: Nag(intervalMinutes: 5, maxDurationMinutes: 60))
        let result = plan([nagging], timers: [TimerEntry(spec: queue, run: TimerRunState().started(at: now))],
                          budget: PlannerBudget(notifications: .max))
        #expect(result.alerts.filter { $0.kind == .queueStep }.count == 2)
        #expect(!result.alerts.contains { $0.kind == .sentinel })
    }

    @Test func runningTimersPlanTheirEnds() {
        let countdown = TimerSpec(title: "Eggs", kind: .countdown(duration: 300))
        let workout = TimerSpec(title: "Workout", kind: .queue(steps: [
            TimerStep(label: "Warm up", duration: 30), TimerStep(label: "Run", duration: 60),
            TimerStep(duration: 90, soundID: "bell-classic"),
        ]))
        let result = plan([], timers: [
            TimerEntry(spec: countdown, run: TimerRunState().started(at: now.addingTimeInterval(-60))),
            TimerEntry(spec: workout, run: TimerRunState().started(at: now)),
        ])
        #expect(result.alerts.compactMap(\.nextFireDate) == [30, 90, 180, 240].map { now.addingTimeInterval($0) })
        #expect(result.alerts.map(\.kind) == [.queueStep, .queueStep, .queueStep, .timerEnd])
        #expect(result.alerts[0].body == "Warm up done. Next: Run (1:00)")
        #expect(result.alerts[1].body == "Run done. Next: Step 3 (1:30)")
        #expect(result.alerts[2].body == "Queue complete")
        #expect(result.alerts[2].soundID == "bell-classic")
        #expect(result.alerts[3].body == "Time's up · 5 min timer")
    }

    @Test func aTimersMessageIsItsAlertBodyWithItsLength() {
        let tea = TimerSpec(title: "Tea", message: "Take the bag out", kind: .countdown(duration: 240))
        let result = plan([], timers: [TimerEntry(spec: tea, run: TimerRunState().started(at: now))])
        #expect(result.alerts.first?.body == "Take the bag out · 4 min timer")
    }

    @Test func pausedTimersHaveNoAlerts() {
        let eggs = TimerSpec(title: "Eggs", kind: .countdown(duration: 300))
        let run = TimerRunState().started(at: now.addingTimeInterval(-60)).paused(at: now)
        #expect(plan([], timers: [TimerEntry(spec: eggs, run: run)]).alerts.isEmpty)
    }

    @Test func eachRunOfATimerGetsNewIdentities() {
        let eggs = TimerSpec(title: "Eggs", kind: .countdown(duration: 300))
        let first = TimerRunState().started(at: now)
        let second = first.started(at: now)
        let ids = [first, second].map { plan([], timers: [TimerEntry(spec: eggs, run: $0)]).alerts.first?.id }
        #expect(ids[0] != ids[1])
    }

    @Test func countUpTargetsAlertOnce() {
        let run = TimerSpec(title: "Run", kind: .countUp(target: 600))
        let result = plan([], timers: [
            TimerEntry(spec: run, run: TimerRunState().started(at: now.addingTimeInterval(-100))),
        ])
        #expect(result.alerts.map(\.kind) == [.countUpTarget])
        #expect(result.alerts.first?.nextFireDate == now.addingTimeInterval(500))
        #expect(result.alerts.first?.body == "Reached 10:00")
    }
}
