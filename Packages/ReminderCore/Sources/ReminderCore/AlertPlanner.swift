import Foundation

/// How many alerts the system will hold for the app.
public struct PlannerBudget: Hashable, Sendable {
    /// iOS keeps at most 64 pending notification requests per app; a few stay free for immediate ones.
    public var notifications: Int
    /// AlarmKit's limit is undocumented and varies by device.
    public var alarms: Int
    /// Location triggers also count against iOS's limit of about 20 monitored regions.
    public var locationRegions: Int
    /// Back-to-back alarms on a locked phone can fire late, so alarm nags are spaced out and capped.
    public var alarmNagMinimumSpacing: Int
    public var alarmNagsPerOccurrence: Int
    public var occurrencesPerReminder: Int

    public init(
        notifications: Int = 58, alarms: Int = 48, locationRegions: Int = 20,
        alarmNagMinimumSpacing: Int = 2, alarmNagsPerOccurrence: Int = 15, occurrencesPerReminder: Int = 64
    ) {
        self.notifications = notifications
        self.alarms = alarms
        self.locationRegions = locationRegions
        self.alarmNagMinimumSpacing = alarmNagMinimumSpacing
        self.alarmNagsPerOccurrence = alarmNagsPerOccurrence
        self.occurrencesPerReminder = occurrencesPerReminder
    }

    /// How often a nag can really alert, in minutes.
    public func nagSpacing(for nag: Nag, asAlarm: Bool) -> Int {
        let spacing = max(1, nag.intervalMinutes)
        return asAlarm ? max(spacing, alarmNagMinimumSpacing) : spacing
    }

    /// How many nags can wait in the system at once. Notifications share their budget with the first alert and with
    /// the sentinel that asks for the app to be opened.
    public func nagsHeldAhead(asAlarm: Bool) -> Int {
        asAlarm ? alarmNagsPerOccurrence : max(0, notifications - 2)
    }
}

public struct TimerEntry: Hashable, Sendable {
    public var spec: TimerSpec
    public var run: TimerRunState

    public init(spec: TimerSpec, run: TimerRunState) {
        self.spec = spec
        self.run = run
    }
}

public struct PlannerInput: Sendable {
    public var reminders: [ReminderSpec]
    public var occurrenceStates: [OccurrenceState]
    /// Running timers whose alerts are notifications. Timers that ring through AlarmKit are scheduled directly by
    /// the app and left out, because AlarmKit keeps their countdown and pause state itself.
    public var timers: [TimerEntry]
    public var now: Date
    /// Must come from `Calendar.reminders(timeZone:firstWeekday:)`.
    public var calendar: Calendar
    public var budget: PlannerBudget
    /// False when AlarmKit is denied; alarm-style reminders then arrive as notifications.
    public var alarmsAvailable: Bool
    public var appName: String

    public init(
        reminders: [ReminderSpec] = [], occurrenceStates: [OccurrenceState] = [], timers: [TimerEntry] = [],
        now: Date, calendar: Calendar, budget: PlannerBudget = PlannerBudget(),
        alarmsAvailable: Bool = true, appName: String = "Nudge"
    ) {
        self.reminders = reminders
        self.occurrenceStates = occurrenceStates
        self.timers = timers
        self.now = now
        self.calendar = calendar
        self.budget = budget
        self.alarmsAvailable = alarmsAvailable
        self.appName = appName
    }
}

public struct PlanResult: Sendable {
    /// Soonest first; location alerts last.
    public var alerts: [PlannedAlert]
    /// Alerts left out for lack of room. A sentinel notification marks where the timed ones begin.
    public var droppedCount: Int
    /// Alerts that wanted AlarmKit but go out as notifications.
    public var alarmFallbackCount: Int
    /// Pending-notification slots used; repeating alerts can take more than one.
    public var notificationRequestCount: Int
    public var alarmCount: Int

    public var isTruncated: Bool { droppedCount > 0 }
}

/// Turns reminders and timers into the alerts to hand to the system. Pure: the same input always gives the same
/// plan, so the app can replan as often as it likes and apply only the difference.
public enum AlertPlanner {
    /// Alerts closer to `now` than this are skipped: they would fire before the system has them.
    static let leadTime: TimeInterval = 1

    public static func plan(_ input: PlannerInput) -> PlanResult {
        var plan = Plan(input: input)
        for reminder in input.reminders where !reminder.isCompleted {
            plan.add(reminder)
        }
        for timer in input.timers {
            plan.add(timer)
        }
        return plan.finish()
    }
}

private struct OccurrenceKey: Hashable {
    var reminderID: UUID
    var occurrence: LocalDateTime
}

/// One of a reminder's main or DayMinder slots, which is what each repeating alert covers.
private struct SlotKey: Hashable {
    var reminderID: UUID
    var index: Int
}

/// Everything that should be scheduled, until `finish()` applies the budgets.
private struct Plan {
    let input: PlannerInput
    let earliest: Date
    var states: [OccurrenceKey: OccurrenceState] = [:]
    var statesByReminder: [UUID: [OccurrenceState]] = [:]
    var locations: [PlannedAlert] = []
    var repeating: [PlannedAlert] = []
    var oneShots: [PlannedAlert] = []
    /// One-shots for each slot a repeating alert covers, in case the repeating alert doesn't fit.
    var standIns: [SlotKey: [PlannedAlert]] = [:]
    var fallbacks = 0

    init(input: PlannerInput) {
        self.input = input
        earliest = input.now.addingTimeInterval(AlertPlanner.leadTime)
        for state in input.occurrenceStates {
            states[OccurrenceKey(reminderID: state.reminderID, occurrence: state.occurrence)] = state
            statesByReminder[state.reminderID, default: []].append(state)
        }
    }

    // MARK: Reminders

    mutating func add(_ reminder: ReminderSpec) {
        let wantsAlarm = reminder.alertStyle == .alarm
        let before = locations.count + repeating.count + oneShots.count
        var delivery = PlannedAlert.Delivery.notification
        switch reminder.trigger {
        case .none:
            return
        case .location(let location):
            // Location triggers exist only as notifications.
            locations.append(alert(
                for: reminder, kind: .main, index: 0, occurrence: nil, delivery: .notification,
                trigger: .location(location), nextFireDate: nil, body: Self.body(for: location), isNagging: false))
        case .time(let trigger):
            if wantsAlarm && input.alarmsAvailable { delivery = .alarm }
            addTime(reminder, trigger: trigger, delivery: delivery)
        }
        if wantsAlarm && delivery == .notification {
            fallbacks += locations.count + repeating.count + oneShots.count - before
        }
    }

    private mutating func addTime(
        _ reminder: ReminderSpec, trigger: TimeTrigger, delivery: PlannedAlert.Delivery
    ) {
        let calendar = trigger.resolvedCalendar(input.calendar)
        let nag = trigger.dayMinder == nil ? trigger.nag : nil
        let slots = trigger.dayMinder?.slotOffsets ?? [0]
        let isNagging = nag != nil || trigger.dayMinder != nil

        let patterns = repeatingPatterns(
            for: reminder, trigger: trigger, slots: slots, delivery: delivery, calendar: calendar)
        for (index, pattern) in (patterns ?? []).enumerated() {
            repeating.append(alert(
                for: reminder, kind: index == 0 ? .main : .dayMinder, index: index, occurrence: nil,
                delivery: delivery, trigger: .repeating(pattern),
                nextFireDate: pattern.nextDate(after: input.now, calendar: calendar),
                body: Self.slotBody(reminder, slot: index, of: slots.count), isNagging: isNagging))
        }

        // What's ahead, plus the latest occurrence if its nags or DayMinder slots are still running. Earlier ones
        // have been taken over by it.
        var occurrences = RecurrenceEngine.occurrences(
            start: trigger.start, rule: trigger.recurrence, calendar: calendar,
            from: input.now, through: .distantFuture, limit: input.budget.occurrencesPerReminder)
        let windowMinutes = max(nag?.maxDurationMinutes ?? 0, slots.last ?? 0)
        if windowMinutes > 0 {
            let started = RecurrenceEngine.occurrences(
                start: trigger.start, rule: trigger.recurrence, calendar: calendar,
                from: input.now.addingTimeInterval(-TimeInterval(windowMinutes * 60)), through: input.now, limit: .max)
            if let underWay = started.last(where: { $0.date < input.now }) { occurrences.insert(underWay, at: 0) }
        }

        for (index, occurrence) in occurrences.enumerated() {
            addOccurrence(
                occurrence, of: reminder, trigger: trigger, nag: nag, slots: slots, isNagging: isNagging,
                delivery: delivery, coveredByPatterns: patterns != nil,
                nextOccurrence: index + 1 < occurrences.count ? occurrences[index + 1].date : nil, calendar: calendar)
        }

        // A snooze, or a move to later, can outlive its occurrence.
        let known = Set(occurrences.map(\.local))
        for state in statesByReminder[reminder.id] ?? [] where state.doneAt == nil && !known.contains(state.occurrence) {
            // A moved one's nags and DayMinder slots carry on after its new time, just as they would after the old.
            let lingering = state.movedTo?.addingTimeInterval(TimeInterval(windowMinutes * 60))
            guard let until = [state.snoozedUntil, lingering].compactMap(\.self).max(), until >= earliest else { continue }
            let date = state.occurrence.date(in: calendar)
            // The one after it still takes over, just as it would have before this occurrence's time went by.
            let following = trigger.recurrence == nil ? nil : RecurrenceEngine.occurrences(
                start: trigger.start, rule: trigger.recurrence, calendar: calendar,
                from: date.addingTimeInterval(1), through: .distantFuture, limit: 2
            ).first { $0.date > date }?.date
            addOccurrence(
                Occurrence(index: -1, local: state.occurrence, date: date),
                of: reminder, trigger: trigger, nag: nag, slots: slots, isNagging: isNagging,
                delivery: delivery, coveredByPatterns: patterns != nil, nextOccurrence: following, calendar: calendar)
        }
    }

    private mutating func addOccurrence(
        _ occurrence: Occurrence, of reminder: ReminderSpec, trigger: TimeTrigger, nag: Nag?, slots: [Int],
        isNagging: Bool, delivery: PlannedAlert.Delivery, coveredByPatterns: Bool, nextOccurrence: Date?,
        calendar: Calendar
    ) {
        let state = states[OccurrenceKey(reminderID: reminder.id, occurrence: occurrence.local)]
        guard state?.doneAt == nil else { return }

        // Moved before it went off: it all happens at the new time instead, as if it had been set for then.
        let when = state?.movedTo ?? occurrence.date
        let whenLocal = state?.movedTo.map { LocalDateTime($0, calendar: calendar) } ?? occurrence.local
        func make(_ kind: PlannedAlert.Kind, _ index: Int, at date: Date, body: String, nagging: Bool) -> PlannedAlert? {
            guard date >= earliest else { return nil }
            return alert(
                for: reminder, kind: kind, index: index, occurrence: occurrence.local, delivery: delivery,
                trigger: .once(date), nextFireDate: date, body: body, isNagging: nagging)
        }
        func schedule(_ kind: PlannedAlert.Kind, _ index: Int, at date: Date, body: String, nagging: Bool) {
            if let made = make(kind, index, at: date, body: body, nagging: nagging) { oneShots.append(made) }
        }

        for (index, offset) in slots.enumerated() {
            // DayMinder slots follow the clock, so "every 45 minutes" stays on the same times through DST.
            let date = offset == 0 ? when : whenLocal.adding(minutes: offset).date(in: calendar)
            // Like nags, the slots give way to the next occurrence, so a reminder that repeats every hour or two
            // doesn't alert two or three times at once.
            if index > 0, let nextOccurrence, date >= nextOccurrence { break }
            guard let made = make(
                index == 0 ? .main : .dayMinder, index, at: date,
                body: Self.slotBody(reminder, slot: index, of: slots.count), nagging: isNagging)
            else { continue }
            if coveredByPatterns {
                standIns[SlotKey(reminderID: reminder.id, index: index), default: []].append(made)
            } else {
                oneShots.append(made)
            }
        }

        for (index, minutes) in trigger.preAlarmMinutes.filter({ $0 > 0 }).sorted(by: >).enumerated() {
            schedule(
                .preAlarm, index, at: when.addingTimeInterval(-TimeInterval(minutes * 60)),
                body: "Coming up in \(RuleDescriber.duration(minutes: minutes))", nagging: false)
        }

        let snoozedUntil = state?.snoozedUntil
        if let snoozedUntil {
            schedule(
                .snooze, state?.snoozeCount ?? 0, at: snoozedUntil,
                body: NotesChecklist.preview(reminder.notes) ?? "Snoozed reminder", nagging: isNagging)
        }

        guard let nag else { return }
        let asAlarm = delivery == .alarm
        let minutes = input.budget.nagSpacing(for: nag, asAlarm: asAlarm)
        let spacing = TimeInterval(minutes * 60)
        // Snoozing moves the nags, but never past the window that started when the reminder fired. The next
        // occurrence takes over from them, so a frequent reminder doesn't alert twice at once.
        var windowEnd = when.addingTimeInterval(TimeInterval(max(nag.maxDurationMinutes, minutes) * 60))
        if let nextOccurrence { windowEnd = min(windowEnd, nextOccurrence.addingTimeInterval(-1)) }
        let base = max(snoozedUntil ?? when, when)
        let total = Int(windowEnd.timeIntervalSince(base) / spacing)
        // Counted from now rather than from the start, so each replan picks up where the last one ran out.
        let next = max(1, Int((earliest.timeIntervalSince(base) / spacing).rounded(.up)))
        // Notifications go one past what fits, so `finish()` sees there are more and leaves a sentinel.
        let ahead = asAlarm ? input.budget.alarmNagsPerOccurrence : input.budget.notifications + 1
        let last = min(total, next + ahead - 1)
        guard next <= last else { return }
        for number in next...last {
            schedule(
                .nag, number, at: base.addingTimeInterval(TimeInterval(number) * spacing),
                body: "Nag \(number) of \(total). Mark it done to stop.", nagging: true)
        }
    }

    /// One native repeating pattern per slot, or nil if the system can't take over this schedule.
    private func repeatingPatterns(
        for reminder: ReminderSpec, trigger: TimeTrigger, slots: [Int],
        delivery: PlannedAlert.Delivery, calendar: Calendar
    ) -> [RepeatPattern]? {
        guard trigger.timeZoneID == nil, let rule = trigger.recurrence, rule.end == .never else { return nil }
        // A moved occurrence needs alerts of its own, which a repeating trigger can't give it, until well after its
        // new time has gone by.
        let movedLately = (statesByReminder[reminder.id] ?? []).contains {
            $0.doneAt == nil && ($0.movedTo.map { $0.addingTimeInterval(86_400) >= input.now } ?? false)
        }
        if movedLately { return nil }
        let start = trigger.start

        var patterns: [RepeatPattern] = []
        for offset in slots {
            let time = start.adding(minutes: offset)
            let dayShift = start.localDate.days(to: time.localDate)
            switch rule.frequency {
            case .days(interval: 1):
                patterns.append(.weekly(.everyDay, hour: time.hour, minute: time.minute))
            case .weeks(interval: 1, on: let chosen):
                let days = chosen.isEmpty ? WeekdaySet([start.localDate.weekday]) : chosen
                patterns.append(.weekly(days.shifted(by: dayShift), hour: time.hour, minute: time.minute))
            case .months(interval: 1, on: .day(let day)) where delivery == .notification && day <= 28 && dayShift == 0:
                patterns.append(.monthly(day: day, hour: time.hour, minute: time.minute))
            case .years(interval: 1) where delivery == .notification && dayShift == 0
                && !(start.month == 2 && start.day == 29):
                patterns.append(.yearly(month: start.month, day: start.day, hour: time.hour, minute: time.minute))
            default:
                return nil
            }
        }

        // A repeating trigger fires at every match from now on. So each slot's next match must be exactly what the
        // series says comes next (one that starts later would otherwise fire early), and nothing in the window
        // up to there may already be done.
        let window = TimeInterval((slots.last ?? 0) * 60)
        let recent = RecurrenceEngine.occurrences(
            start: start, rule: rule, calendar: calendar,
            from: input.now.addingTimeInterval(-window - 60), through: .distantFuture, limit: 3)
        var latest = input.now
        for (index, offset) in slots.enumerated() {
            let expected = recent.lazy
                .map { offset == 0 ? $0.date : $0.local.adding(minutes: offset).date(in: calendar) }
                .first { $0 > input.now }
            guard let expected, patterns[index].nextDate(after: input.now, calendar: calendar) == expected else {
                return nil
            }
            latest = max(latest, expected)
        }
        for occurrence in recent where occurrence.date <= latest {
            // Done early, snoozed or moved: a repeating trigger would still go off at the usual time.
            let state = states[OccurrenceKey(reminderID: reminder.id, occurrence: occurrence.local)]
            if state?.doneAt != nil || state?.snoozedUntil != nil || state?.movedTo != nil {
                return nil
            }
        }
        // The same goes for any later occurrence already dealt with, such as one marked done ahead of time.
        for state in statesByReminder[reminder.id] ?? []
        where state.doneAt != nil || state.snoozedUntil != nil || state.movedTo != nil {
            let date = state.occurrence.date(in: calendar)
            // States left over from before the schedule was changed don't count.
            if date > latest,
               RecurrenceEngine.next(start: start, rule: rule, calendar: calendar, onOrAfter: date)?.local == state.occurrence {
                return nil
            }
        }
        return patterns
    }

    private func alert(
        for reminder: ReminderSpec, kind: PlannedAlert.Kind, index: Int, occurrence: LocalDateTime?,
        delivery: PlannedAlert.Delivery, trigger: PlannedAlert.Trigger, nextFireDate: Date?, body: String,
        isNagging: Bool
    ) -> PlannedAlert {
        let slot = switch trigger {
        case .once: occurrence?.description ?? "once"
        case .repeating: "repeat"
        case .location: "location"
        }
        return PlannedAlert(
            key: "r.\(reminder.id.uuidString).\(slot).\(kind.rawValue).\(index)", owner: .reminder(reminder.id),
            occurrence: occurrence, kind: kind, index: index, delivery: delivery, trigger: trigger,
            nextFireDate: nextFireDate, title: reminder.title.isEmpty ? "Reminder" : reminder.title, body: body,
            soundID: reminder.soundID, snoozeMinutes: reminder.snoozeMinutes, isNagging: isNagging)
    }

    private static func slotBody(_ reminder: ReminderSpec, slot: Int, of count: Int) -> String {
        count > 1 ? "DayMinder \(slot + 1) of \(count)" : NotesChecklist.preview(reminder.notes) ?? ""
    }

    private static func body(for location: LocationTrigger) -> String {
        let place = location.placeName.isEmpty ? "the location" : location.placeName
        switch (location.onArrive, location.onLeave) {
        case (true, true): return "Arriving at or leaving \(place)"
        case (false, true): return "Leaving \(place)"
        default: return "Arriving at \(place)"
        }
    }

    // MARK: Timers

    mutating func add(_ timer: TimerEntry) {
        let spec = timer.spec
        for time in TimerMath.upcomingAlerts(of: spec.kind, run: timer.run, at: input.now) where time.date >= earliest {
            var kind = PlannedAlert.Kind.timerEnd
            var body = spec.message.isEmpty ? "Time's up" : spec.message
            var soundID = spec.soundID
            switch spec.kind {
            case .countdown(let duration):
                body += " · \(TimerMath.length(duration)) timer"
            case .countUp(let target):
                kind = .countUpTarget
                body = "Reached \(TimerMath.clock(target ?? 0))"
            case .queue(let steps):
                kind = .queueStep
                soundID = steps[time.index].soundID ?? spec.soundID
                if time.index + 1 < steps.count {
                    let next = steps[time.index + 1]
                    body = "\(Self.label(steps[time.index], time.index)) done. "
                        + "Next: \(Self.label(next, time.index + 1)) (\(TimerMath.clock(next.duration)))"
                } else if spec.message.isEmpty {
                    body = "Queue complete"
                }
            }
            oneShots.append(PlannedAlert(
                key: "t.\(spec.id.uuidString).\(timer.run.runID).\(kind.rawValue).\(time.index)",
                owner: .timer(spec.id), occurrence: nil, kind: kind, index: time.index, delivery: .notification,
                trigger: .once(time.date), nextFireDate: time.date, title: spec.title.isEmpty ? "Timer" : spec.title,
                body: body, soundID: soundID, snoozeMinutes: 0, isNagging: false))
        }
    }

    private static func label(_ step: TimerStep, _ index: Int) -> String {
        step.label.isEmpty ? "Step \(index + 1)" : step.label
    }

    // MARK: Budgets

    mutating func finish() -> PlanResult {
        let budget = input.budget
        var notificationSlots = max(0, budget.notifications)
        var alarmSlots = max(0, budget.alarms)
        var kept: [PlannedAlert] = []
        var dropped = 0

        // Location alerts first: they can fire at any moment.
        for (index, alert) in locations.enumerated() {
            if index < budget.locationRegions, notificationSlots > 0 {
                kept.append(alert)
                notificationSlots -= 1
            } else {
                dropped += 1
            }
        }

        // Then repeating alerts, since each covers every future occurrence. One that doesn't fit hands over to its
        // one-shots, so it still alerts as far as there's room and the sentinel marks where it stops.
        var pool = oneShots
        var admitted: [(alert: PlannedAlert, fellBack: Bool)] = []
        for var alert in repeating.sorted(by: fireOrder) {
            let wantedAlarm = alert.delivery == .alarm
            if wantedAlarm {
                if alarmSlots > 0 {
                    alarmSlots -= 1
                    kept.append(alert)
                    continue
                }
                alert.delivery = .notification
            }
            let cost = alert.notificationRequestIDs.count
            if cost <= notificationSlots {
                notificationSlots -= cost
                admitted.append((alert, wantedAlarm))
            } else {
                pool += standIns(for: alert)
            }
        }
        // One-shots waiting with every slot taken would be lost without a word, so the last repeating alert gives
        // way to its one-shots and leaves room for the sentinel.
        let needsSlot = pool.contains { $0.delivery == .notification } || pool.count > alarmSlots
        if notificationSlots == 0, needsSlot, let last = admitted.popLast() {
            notificationSlots += last.alert.notificationRequestIDs.count
            pool += standIns(for: last.alert)
        }
        for (alert, fellBack) in admitted {
            kept.append(alert)
            if fellBack { fallbacks += 1 }
        }

        // One-shots soonest first. Alarms that don't fit become notifications.
        var notifications: [PlannedAlert] = []
        for var alert in pool.sorted(by: fireOrder) {
            if alert.delivery == .alarm {
                if alarmSlots > 0 {
                    alarmSlots -= 1
                    kept.append(alert)
                    continue
                }
                alert.delivery = .notification
                fallbacks += 1
            }
            notifications.append(alert)
        }
        if notifications.count <= notificationSlots {
            kept += notifications
        } else if notificationSlots > 0 {
            // Save the last slot for a sentinel, timed for the first alert that didn't fit.
            let fitting = notificationSlots - 1
            kept += notifications.prefix(fitting)
            kept.append(sentinel(at: notifications[fitting].nextFireDate ?? input.now))
            dropped += notifications.count - fitting
        } else {
            dropped += notifications.count
        }

        for index in kept.indices { kept[index].assignStableID() }
        kept.sort(by: fireOrder)
        return PlanResult(
            alerts: kept,
            droppedCount: dropped,
            alarmFallbackCount: fallbacks,
            notificationRequestCount: kept.filter { $0.delivery == .notification }
                .reduce(0) { $0 + $1.notificationRequestIDs.count },
            alarmCount: kept.filter { $0.delivery == .alarm }.count)
    }

    private func standIns(for alert: PlannedAlert) -> [PlannedAlert] {
        guard case .reminder(let id) = alert.owner else { return [] }
        return standIns[SlotKey(reminderID: id, index: alert.index)] ?? []
    }

    private func sentinel(at date: Date) -> PlannedAlert {
        PlannedAlert(
            key: "app.sentinel", owner: .app, occurrence: nil, kind: .sentinel, index: 0, delivery: .notification,
            trigger: .once(date), nextFireDate: date, title: "Open \(input.appName)",
            body: "Some upcoming reminders aren't scheduled yet. Open the app to schedule them.",
            soundID: SoundID.appDefault, snoozeMinutes: 0, isNagging: false)
    }
}

private func fireOrder(_ a: PlannedAlert, _ b: PlannedAlert) -> Bool {
    let first = a.nextFireDate ?? .distantFuture
    let second = b.nextFireDate ?? .distantFuture
    if first != second { return first < second }
    if a.kind.priority != b.kind.priority { return a.kind.priority < b.kind.priority }
    return a.key < b.key
}

private extension PlannedAlert.Kind {
    /// Breaks ties between alerts due at the same moment.
    var priority: Int {
        switch self {
        case .main: 0
        case .snooze: 1
        case .timerEnd: 2
        case .queueStep: 3
        case .countUpTarget: 4
        case .preAlarm: 5
        case .dayMinder: 6
        case .nag: 7
        case .sentinel: 8
        }
    }
}
