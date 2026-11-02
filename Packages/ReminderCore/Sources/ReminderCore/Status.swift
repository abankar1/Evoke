import Foundation

/// Where a reminder stands at a given moment.
public struct ReminderStatus: Hashable, Sendable {
    public enum Section: Int, CaseIterable, Hashable, Sendable {
        /// Has gone off and is waiting for Done or Snooze.
        case due
        case today
        case upcoming
        case location
        case noDate
        case done
    }

    public var section: Section
    /// The occurrence Done and Snooze act on: the one that went off, or failing that the next one.
    public var occurrence: Occurrence?
    /// When it next alerts.
    public var nextDate: Date?
    public var snoozedUntil: Date?

    public init(section: Section, occurrence: Occurrence? = nil, nextDate: Date? = nil, snoozedUntil: Date? = nil) {
        self.section = section
        self.occurrence = occurrence
        self.nextDate = nextDate
        self.snoozedUntil = snoozedUntil
    }
}

public enum ReminderTimeline {
    public static func status(
        of reminder: ReminderSpec, states: [OccurrenceState], now: Date, calendar: Calendar
    ) -> ReminderStatus {
        if reminder.isCompleted { return ReminderStatus(section: .done) }
        switch reminder.trigger {
        case .none:
            return ReminderStatus(section: .noDate)
        case .location:
            return ReminderStatus(section: .location)
        case .time(let trigger):
            return status(
                of: trigger, states: states.filter { $0.reminderID == reminder.id }, now: now, calendar: calendar)
        }
    }

    private static func status(
        of trigger: TimeTrigger, states: [OccurrenceState], now: Date, calendar: Calendar
    ) -> ReminderStatus {
        let pinned = trigger.resolvedCalendar(calendar)
        let byOccurrence = Dictionary(states.map { ($0.occurrence, $0) }, uniquingKeysWith: { _, last in last })
        func isDone(_ occurrence: Occurrence) -> Bool { byOccurrence[occurrence.local]?.doneAt != nil }
        func isSnoozed(_ occurrence: Occurrence) -> Bool { (byOccurrence[occurrence.local]?.snoozedUntil ?? now) > now }
        func section(for date: Date) -> ReminderStatus.Section {
            LocalDate(date, calendar: calendar) == LocalDate(now, calendar: calendar) ? .today : .upcoming
        }

        // Occurrences marked done early are skipped, so look far enough ahead to get past all of them.
        let ahead = RecurrenceEngine.occurrences(
            start: trigger.start, rule: trigger.recurrence, calendar: pinned, from: now, through: .distantFuture,
            limit: states.count + 2)
        let next = ahead.first { $0.date > now && !isDone($0) }

        let latest = RecurrenceEngine.latest(
            start: trigger.start, rule: trigger.recurrence, calendar: pinned, onOrBefore: now)
        if let latest, !isDone(latest), !isSnoozed(latest) {
            return ReminderStatus(section: .due, occurrence: latest, nextDate: next?.date)
        }

        // Nothing needs attention yet, so it's whichever comes back first.
        let snooze = states
            .filter { $0.doneAt == nil && ($0.snoozedUntil ?? now) > now }
            .min { ($0.snoozedUntil ?? now) < ($1.snoozedUntil ?? now) }
        if let snooze, let until = snooze.snoozedUntil, until <= next?.date ?? .distantFuture {
            let occurrence = Occurrence(index: -1, local: snooze.occurrence, date: snooze.occurrence.date(in: pinned))
            return ReminderStatus(section: section(for: until), occurrence: occurrence, nextDate: until, snoozedUntil: until)
        }
        if let next {
            return ReminderStatus(
                section: section(for: next.date), occurrence: next, nextDate: next.date, snoozedUntil: snooze?.snoozedUntil)
        }
        return ReminderStatus(section: .done)
    }
}

/// What changed when the user acted on a reminder.
public struct ReminderChange: Hashable, Sendable {
    public var reminder: ReminderSpec
    public var states: [OccurrenceState]

    public init(reminder: ReminderSpec, states: [OccurrenceState] = []) {
        self.reminder = reminder
        self.states = states
    }
}

public enum ReminderActions {
    /// Completes a one-off reminder. For a repeating one, completes `occurrence` (by default the current one) and
    /// any older snoozes still waiting, and the whole reminder if that was the last occurrence.
    public static func markDone(
        _ reminder: ReminderSpec, states: [OccurrenceState], occurrence: LocalDateTime? = nil, now: Date,
        calendar: Calendar
    ) -> ReminderChange {
        var updated = reminder
        func complete() {
            updated.isCompleted = true
            updated.completedAt = now
        }

        let mine = states.filter { $0.reminderID == reminder.id }
        guard case .time(let trigger) = reminder.trigger, let rule = trigger.recurrence,
              let target = occurrence ?? ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar).occurrence?.local
        else {
            complete()
            return ReminderChange(reminder: updated)
        }

        var changed = mine.filter { $0.occurrence < target && $0.doneAt == nil && $0.snoozedUntil != nil }
        changed.append(mine.first { $0.occurrence == target } ?? OccurrenceState(reminderID: reminder.id, occurrence: target))
        for index in changed.indices {
            changed[index].doneAt = now
            changed[index].snoozedUntil = nil
        }

        let pinned = trigger.resolvedCalendar(calendar)
        let after = target.date(in: pinned).addingTimeInterval(1)
        if RecurrenceEngine.next(start: trigger.start, rule: rule, calendar: pinned, onOrAfter: after) == nil {
            complete()
        }
        return ReminderChange(reminder: updated, states: changed)
    }

    /// Moves `occurrence` (by default the current one) to `until`. Nil for a reminder with no time to move.
    public static func snooze(
        _ reminder: ReminderSpec, states: [OccurrenceState], occurrence: LocalDateTime? = nil, until: Date, now: Date,
        calendar: Calendar
    ) -> ReminderChange? {
        guard case .time = reminder.trigger, !reminder.isCompleted else { return nil }
        let mine = states.filter { $0.reminderID == reminder.id }
        let current = ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar).occurrence?.local
        guard let target = occurrence ?? current else { return nil }
        var state = mine.first { $0.occurrence == target } ?? OccurrenceState(reminderID: reminder.id, occurrence: target)
        state.snoozedUntil = until
        state.snoozeCount += 1
        return ReminderChange(reminder: reminder, states: [state])
    }
}

/// The reminders screen: everything that matches, grouped and in order.
public enum ReminderList {
    public struct Row: Hashable, Sendable, Identifiable {
        public var reminder: ReminderSpec
        public var status: ReminderStatus
        public var id: UUID { reminder.id }
    }

    public struct Group: Hashable, Sendable, Identifiable {
        public var section: ReminderStatus.Section
        public var rows: [Row]
        public var id: ReminderStatus.Section { section }
    }

    public static func groups(
        reminders: [ReminderSpec], states: [OccurrenceState], categoryID: UUID? = nil, search: String = "", now: Date,
        calendar: Calendar
    ) -> [Group] {
        let statesByReminder = Dictionary(grouping: states, by: \.reminderID)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = reminders
            .filter { categoryID == nil || $0.categoryID == categoryID }
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) || $0.notes.localizedStandardContains(query) }
            .map { reminder in
                Row(
                    reminder: reminder,
                    status: ReminderTimeline.status(
                        of: reminder, states: statesByReminder[reminder.id] ?? [], now: now, calendar: calendar))
            }
        let bySection = Dictionary(grouping: rows, by: \.status.section)
        return ReminderStatus.Section.allCases.compactMap { section in
            guard let rows = bySection[section] else { return nil }
            return Group(section: section, rows: rows.sorted(by: order(for: section)))
        }
    }

    private static func order(for section: ReminderStatus.Section) -> (Row, Row) -> Bool {
        switch section {
        case .due:
            { ($0.status.occurrence?.date ?? .distantPast) < ($1.status.occurrence?.date ?? .distantPast) }
        case .today, .upcoming:
            { ($0.status.nextDate ?? .distantFuture) < ($1.status.nextDate ?? .distantFuture) }
        case .location, .noDate:
            { $0.reminder.createdAt > $1.reminder.createdAt }
        case .done:
            { ($0.reminder.completedAt ?? .distantPast) > ($1.reminder.completedAt ?? .distantPast) }
        }
    }
}

/// One-tap times for a new reminder.
public struct QuickTime: Hashable, Sendable, Identifiable {
    public var label: String
    public var start: LocalDateTime
    public var id: String { label }
}

public enum QuickTimes {
    public static func options(
        now: Date, calendar: Calendar, morningHour: Int = 9, eveningHour: Int = 18
    ) -> [QuickTime] {
        // Times are whole minutes, so round up rather than land a few seconds short.
        func after(minutes: Int) -> LocalDateTime {
            LocalDateTime(now.addingTimeInterval(TimeInterval(minutes * 60 + 59)), calendar: calendar)
        }
        let today = LocalDate(now, calendar: calendar)
        var options = [
            QuickTime(label: "10 min", start: after(minutes: 10)),
            QuickTime(label: "1 hour", start: after(minutes: 60)),
        ]
        let evening = LocalDateTime(today, hour: eveningHour, minute: 0)
        if evening.date(in: calendar) > now.addingTimeInterval(3_600) {
            options.append(QuickTime(label: "This evening", start: evening))
        }
        options.append(QuickTime(
            label: "Tomorrow \(morningHour):00", start: LocalDateTime(today.adding(days: 1), hour: morningHour, minute: 0)))
        return options
    }
}
