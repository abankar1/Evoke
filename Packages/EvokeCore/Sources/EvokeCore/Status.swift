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
        /// When it goes off: where it was moved to, if it was.
        func effective(_ occurrence: Occurrence) -> Date { byOccurrence[occurrence.local]?.movedTo ?? occurrence.date }
        let moved = states.filter { $0.doneAt == nil && $0.movedTo != nil }
            .map { Occurrence(index: -1, local: $0.occurrence, date: $0.occurrence.date(in: pinned)) }
        func section(for date: Date) -> ReminderStatus.Section {
            LocalDate(date, calendar: calendar) == LocalDate(now, calendar: calendar) ? .today : .upcoming
        }

        // Occurrences marked done early are skipped, so look far enough ahead to get past all of them.
        let ahead = RecurrenceEngine.occurrences(
            start: trigger.start, rule: trigger.recurrence, calendar: pinned, from: now, through: .distantFuture,
            limit: states.count + 2)
        // A moved occurrence can come before ones that are still where they were, or after them.
        var coming = ahead.filter { !isDone($0) && effective($0) > now }
        for occurrence in moved where effective(occurrence) > now && !coming.contains(where: { $0.local == occurrence.local }) {
            coming.append(occurrence)
        }
        let next = coming.min { effective($0) < effective($1) }

        let latest = RecurrenceEngine.latest(
            start: trigger.start, rule: trigger.recurrence, calendar: pinned, onOrBefore: now)
        // The latest to have gone off, counting ones moved into the past and not ones moved past now.
        var gone = moved.filter { effective($0) <= now }
        if let latest, !gone.contains(where: { $0.local == latest.local }), effective(latest) <= now { gone.append(latest) }
        if let due = gone.filter({ !isDone($0) && !isSnoozed($0) }).max(by: { effective($0) < effective($1) }) {
            // Its date is when it really went off, which is what the list shows.
            let wentOff = Occurrence(index: due.index, local: due.local, date: effective(due))
            return ReminderStatus(section: .due, occurrence: wentOff, nextDate: next.map(effective))
        }

        // Nothing needs attention yet, so it's whichever comes back first.
        let snooze = states
            .filter { $0.doneAt == nil && ($0.snoozedUntil ?? now) > now }
            .min { ($0.snoozedUntil ?? now) < ($1.snoozedUntil ?? now) }
        if let snooze, let until = snooze.snoozedUntil, until <= next.map(effective) ?? .distantFuture {
            let occurrence = Occurrence(index: -1, local: snooze.occurrence, date: snooze.occurrence.date(in: pinned))
            return ReminderStatus(section: section(for: until), occurrence: occurrence, nextDate: until, snoozedUntil: until)
        }
        if let next {
            let date = effective(next)
            return ReminderStatus(section: section(for: date), occurrence: next, nextDate: date, snoozedUntil: snooze?.snoozedUntil)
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
    /// any older snoozes or moves still waiting, and the whole reminder if that was the last occurrence. Older ones
    /// that already went off are cleared rather than completed, so they don't show in Done. Finishing the current
    /// repeat, or one after it, unticks the checklist, so the next repeat starts afresh.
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
        let currentRepeat = ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar).occurrence?.local
        guard case .time(let trigger) = reminder.trigger, let rule = trigger.recurrence,
              let target = occurrence ?? currentRepeat
        else {
            complete()
            return ReminderChange(reminder: updated)
        }

        var changed: [OccurrenceState] = []
        for var older in mine where older.occurrence < target && older.doneAt == nil
            && (older.snoozedUntil != nil || older.movedTo != nil) {
            if (older.snoozedUntil ?? .distantPast) > now || (older.movedTo ?? .distantPast) > now {
                // Still waiting to go off, so Done covers it too.
                older.doneAt = now
            } else {
                // Already went off and was missed: it isn't done, but it shouldn't come back as due either.
                older.movedTo = nil
            }
            older.snoozedUntil = nil
            changed.append(older)
        }
        var current = mine.first { $0.occurrence == target } ?? OccurrenceState(reminderID: reminder.id, occurrence: target)
        current.doneAt = now
        current.snoozedUntil = nil
        changed.append(current)

        let pinned = trigger.resolvedCalendar(calendar)
        let after = target.date(in: pinned).addingTimeInterval(1)
        if RecurrenceEngine.next(start: trigger.start, rule: rule, calendar: pinned, onOrAfter: after) == nil {
            // The last one: its ticks are kept, as a record of what was done.
            complete()
        } else if target >= currentRepeat ?? target {
            // An older repeat finished late leaves alone the ticks made for the current one.
            updated.notes = NotesChecklist.unticked(updated.notes)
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
        let status = ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar)
        var current = status.occurrence?.local
        // While a snooze is waiting, the status can point at the next occurrence because that comes first, but
        // snoozing again is about the one that already went off.
        if status.section != .due, let until = status.snoozedUntil,
           let waiting = mine.first(where: { $0.doneAt == nil && $0.snoozedUntil == until }) {
            current = waiting.occurrence
        }
        guard let target = occurrence ?? current else { return nil }
        var state = mine.first { $0.occurrence == target } ?? OccurrenceState(reminderID: reminder.id, occurrence: target)
        state.snoozedUntil = until
        state.snoozeCount += 1
        return ReminderChange(reminder: reminder, states: [state])
    }

    /// Takes one occurrence back out of Done, for when it was ticked by mistake. Nil if it wasn't done.
    public static func reopen(_ reminder: ReminderSpec, states: [OccurrenceState], occurrence: LocalDateTime) -> ReminderChange? {
        guard var state = states.first(where: { $0.reminderID == reminder.id && $0.occurrence == occurrence }),
              state.doneAt != nil
        else { return nil }
        state.doneAt = nil
        state.snoozedUntil = nil
        var reminder = reminder
        // Done on its last occurrence finished the whole reminder, so that comes back too.
        reminder.isCompleted = false
        reminder.completedAt = nil
        return ReminderChange(reminder: reminder, states: [state])
    }

    /// One of the quick ways to move a reminder: an hour or a day, either way.
    public enum Shift: CaseIterable, Hashable, Sendable {
        case hourEarlier, hourLater, dayEarlier, dayLater
    }

    /// `date` moved by `shift`.
    public static func applying(_ shift: Shift, to date: Date, calendar: Calendar) -> Date {
        switch shift {
        case .hourEarlier: date.addingTimeInterval(-3_600)
        case .hourLater: date.addingTimeInterval(3_600)
        case .dayEarlier: calendar.date(byAdding: .day, value: -1, to: date) ?? date.addingTimeInterval(-86_400)
        case .dayLater: calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
        }
    }

    /// Where a reminder can be moved: the time it's at now (now itself, for one that has gone off), and for a
    /// repeating one the next occurrence, which it has to stay before.
    public struct MoveRange: Hashable, Sendable {
        public var current: Date
        public var before: Date?

        /// Whether `date` is somewhere it can go: after now, and before the next occurrence.
        public func allows(_ date: Date, now: Date) -> Bool { date > now && date < before ?? .distantFuture }
    }

    public static func moveRange(
        _ reminder: ReminderSpec, states: [OccurrenceState], now: Date, calendar: Calendar
    ) -> MoveRange? {
        guard case .time(let trigger) = reminder.trigger, !reminder.isCompleted else { return nil }
        let status = ReminderTimeline.status(
            of: reminder, states: states.filter { $0.reminderID == reminder.id }, now: now, calendar: calendar)
        guard let occurrence = status.occurrence else { return nil }
        let current: Date
        switch status.section {
        case .due: current = now
        case .today, .upcoming:
            guard let next = status.nextDate else { return nil }
            current = next
        default: return nil
        }
        let pinned = trigger.resolvedCalendar(calendar)
        let original = occurrence.local.date(in: pinned)
        let following = trigger.recurrence == nil ? nil : RecurrenceEngine.occurrences(
            start: trigger.start, rule: trigger.recurrence, calendar: pinned,
            from: original.addingTimeInterval(1), through: .distantFuture, limit: 2
        ).first { $0.date > original }?.date
        return MoveRange(current: current, before: following)
    }

    /// What the editor shows for a reminder's time. A repeating reminder is shown from the repeat it's on, the one
    /// that's due or else the next, rather than from the day it was first set, so a new time or repeat saved there
    /// starts from that repeat. A one-off is shown where it goes off now, if it was moved or snoozed.
    public struct EditStart: Hashable, Sendable {
        /// The trigger as the editor shows it. For a repeating reminder it starts at the repeat it's on, and an end
        /// after a number of times counts only the ones still to come.
        public var trigger: TimeTrigger
        /// For a repeating reminder: the set time of the repeat it's on.
        public var occurrence: LocalDateTime?
        /// For a repeating reminder: when that repeat goes off instead, if it alone was moved or snoozed.
        public var movedTo: Date?

        public init(trigger: TimeTrigger, occurrence: LocalDateTime? = nil, movedTo: Date? = nil) {
            self.trigger = trigger
            self.occurrence = occurrence
            self.movedTo = movedTo
        }
    }

    /// Nil when the editor shows the reminder as it's stored: one without a time, one that's finished, or a one-off
    /// at its own time.
    public static func editStart(
        _ reminder: ReminderSpec, states: [OccurrenceState], now: Date, calendar: Calendar
    ) -> EditStart? {
        guard case .time(let trigger) = reminder.trigger, !reminder.isCompleted else { return nil }
        let mine = states.filter { $0.reminderID == reminder.id }
        let status = ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar)
        let pinned = trigger.resolvedCalendar(calendar)
        guard let rule = trigger.recurrence else {
            // One that has gone off keeps its own time; one still to come shows where it goes off.
            guard status.section != .due, let next = status.nextDate else { return nil }
            var shown = trigger
            shown.start = LocalDateTime(next, calendar: pinned)
            return shown == trigger ? nil : EditStart(trigger: shown)
        }
        guard let local = status.occurrence?.local else { return nil }
        let date = local.date(in: pinned)
        // Looked up again for its place in the series, which a moved or snoozed one doesn't carry.
        guard let current = RecurrenceEngine.occurrences(
            start: trigger.start, rule: rule, calendar: pinned, from: date, through: date, limit: 2
        ).first(where: { $0.local == local }) else { return nil }
        var shown = trigger
        shown.start = current.local
        if case .afterOccurrences(let count) = rule.end {
            shown.recurrence?.end = .afterOccurrences(max(1, count - current.index))
        }
        let state = mine.first { $0.occurrence == local && $0.doneAt == nil }
        let later = [state?.snoozedUntil, state?.movedTo].compactMap { $0 }.filter { $0 > now }
        return EditStart(trigger: shown, occurrence: local, movedTo: later.first)
    }

    /// Moves a reminder by `shift`, or nil if it can't go that way. See `moved(_:states:to:now:calendar:)`.
    public static func shifted(
        _ reminder: ReminderSpec, states: [OccurrenceState], by shift: Shift, now: Date, calendar: Calendar
    ) -> ReminderChange? {
        guard let range = moveRange(reminder, states: states, now: now, calendar: calendar) else { return nil }
        return moved(reminder, states: states, to: applying(shift, to: range.current, calendar: calendar), now: now, calendar: calendar)
    }

    /// Moves a reminder to `target`, or nil if it can't go there. One that has gone off is snoozed until then, one
    /// already snoozed has its snooze moved, and one still to come is moved itself. Nothing moves into the past,
    /// except that taking a snooze back that far just makes the reminder due again, which undoes it. A repeating
    /// reminder never moves onto or past its next occurrence, which would leave two of it at once.
    public static func moved(
        _ reminder: ReminderSpec, states: [OccurrenceState], to target: Date, now: Date, calendar: Calendar
    ) -> ReminderChange? {
        guard case .time(let trigger) = reminder.trigger, !reminder.isCompleted,
              let range = moveRange(reminder, states: states, now: now, calendar: calendar)
        else { return nil }
        let mine = states.filter { $0.reminderID == reminder.id }
        let status = ReminderTimeline.status(of: reminder, states: mine, now: now, calendar: calendar)
        guard let occurrence = status.occurrence, target < range.before ?? .distantFuture else { return nil }
        let original = occurrence.local.date(in: trigger.resolvedCalendar(calendar))
        var state = mine.first { $0.occurrence == occurrence.local }
            ?? OccurrenceState(reminderID: reminder.id, occurrence: occurrence.local)
        switch status.section {
        case .due:
            guard target > now else { return nil }
            state.snoozedUntil = target
            state.snoozeCount += 1
        default:
            if status.snoozedUntil == range.current {
                state.snoozedUntil = target > now ? target : nil
            } else {
                guard target > now else { return nil }
                // Back where it started is simply not moved.
                state.movedTo = target == original ? nil : target
            }
        }
        return ReminderChange(reminder: reminder, states: [state])
    }
}

/// The reminders screen: everything that matches, grouped and in order.
public enum ReminderList {
    /// What the list shows. The choice is kept until it's changed back.
    public enum Show: String, CaseIterable, Hashable, Sendable {
        case all, upcoming, done
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public var reminder: ReminderSpec
        public var status: ReminderStatus
        /// Set for one finished occurrence of a repeating reminder, which is listed in Done on its own.
        public var doneOccurrence: LocalDateTime?
        /// When it was marked done, for anything in Done.
        public var doneAt: Date?
        public var id: UUID { reminder.id }
        /// Unique in the list, where a repeating reminder can be in Done several times as well as still to come.
        public var key: String { doneOccurrence.map { "\(reminder.id.uuidString)|\($0)" } ?? reminder.id.uuidString }

        public init(reminder: ReminderSpec, status: ReminderStatus, doneOccurrence: LocalDateTime? = nil, doneAt: Date? = nil) {
            self.reminder = reminder
            self.status = status
            self.doneOccurrence = doneOccurrence
            self.doneAt = doneAt
        }
    }

    public struct Group: Hashable, Sendable, Identifiable {
        public var section: ReminderStatus.Section
        public var rows: [Row]
        public var id: ReminderStatus.Section { section }
    }

    public static func groups(
        reminders: [ReminderSpec], states: [OccurrenceState], categoryID: UUID? = nil, search: String = "",
        show: Show = .all, now: Date, calendar: Calendar
    ) -> [Group] {
        let statesByReminder = Dictionary(grouping: states, by: \.reminderID)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = reminders
            .filter { categoryID == nil || $0.categoryID == categoryID }
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) || $0.notes.localizedStandardContains(query) }
        var rows = matching.map { reminder in
            let status = ReminderTimeline.status(
                of: reminder, states: statesByReminder[reminder.id] ?? [], now: now, calendar: calendar)
            return Row(reminder: reminder, status: status, doneAt: status.section == .done ? reminder.completedAt : nil)
        }
        // A repeating reminder carries on after each Done, so its finished occurrences are listed by themselves. One
        // that has finished altogether is a single row, like a one-off.
        for reminder in matching where !reminder.isCompleted {
            for state in statesByReminder[reminder.id] ?? [] {
                guard let doneAt = state.doneAt else { continue }
                rows.append(Row(
                    reminder: reminder, status: ReminderStatus(section: .done), doneOccurrence: state.occurrence,
                    doneAt: doneAt))
            }
        }
        let shown = rows.filter {
            switch show {
            case .upcoming: $0.status.section != .done
            case .done: $0.status.section == .done
            case .all: true
            }
        }
        let bySection = Dictionary(grouping: shown, by: \.status.section)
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
            { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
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
        // Times are whole minutes, so round up rather than land a few seconds short. Just after the clocks go back
        // the result is marked as the second run through the repeated hour, so it isn't read as an hour ago.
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
