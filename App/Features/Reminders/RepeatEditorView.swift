import ReminderCore
import SwiftUI

enum RepeatUnit: String, CaseIterable, Identifiable {
    case minutes, hours, days, weeks, months, years

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

extension RecurrenceRule.Frequency {
    var unit: RepeatUnit {
        switch self {
        case .minutes: .minutes
        case .hours: .hours
        case .days: .days
        case .weeks: .weeks
        case .months: .months
        case .years: .years
        }
    }

    var interval: Int {
        switch self {
        case .minutes(let interval), .hours(let interval), .days(let interval), .years(let interval): interval
        case .weeks(let interval, _), .months(let interval, _): interval
        }
    }

    func with(interval: Int) -> Self {
        switch self {
        case .minutes: .minutes(interval: interval)
        case .hours: .hours(interval: interval)
        case .days: .days(interval: interval)
        case .weeks(_, let on): .weeks(interval: interval, on: on)
        case .months(_, let on): .months(interval: interval, on: on)
        case .years: .years(interval: interval)
        }
    }

    static func make(unit: RepeatUnit, interval: Int, start: LocalDateTime) -> Self {
        switch unit {
        case .minutes: .minutes(interval: interval)
        case .hours: .hours(interval: interval)
        case .days: .days(interval: interval)
        case .weeks: .weeks(interval: interval, on: [start.localDate.weekday])
        case .months: .months(interval: interval, on: .day(start.day))
        case .years: .years(interval: interval)
        }
    }
}

extension RecurrenceRule.MonthlyPattern {
    /// The ways a month can match `start`: its day, its weekday position, and "last" where that applies.
    static func choices(for start: LocalDateTime) -> [Self] {
        let date = start.localDate
        var choices: [Self] = [.day(start.day)]
        let ordinal = (start.day - 1) / 7 + 1
        if ordinal <= 4 { choices.append(.weekday(date.weekday, ordinal: ordinal)) }
        let length = LocalDate.daysInMonth(year: start.year, month: start.month)
        if start.day + 7 > length { choices.append(.weekday(date.weekday, ordinal: -1)) }
        if start.day == length { choices.append(.lastDay) }
        return choices
    }
}

/// Common repeats in one tap; the custom section below covers the rest.
struct RepeatEditorView: View {
    private enum EndChoice: Hashable {
        case never, afterCount, onDate
    }

    @Binding var rule: RecurrenceRule?
    let start: LocalDateTime

    private var presets: [(String, RecurrenceRule?)] {
        [
            ("Never", nil),
            ("Every Day", .daily),
            ("Weekdays", .weekdays),
            ("Weekends", .weekends),
            ("Every Week", RecurrenceRule(.weeks(interval: 1, on: [start.localDate.weekday]))),
            ("Every Month", RecurrenceRule(.months(interval: 1, on: .day(start.day)))),
            ("Every Year", .yearly),
        ]
    }

    var body: some View {
        Form {
            Section {
                ForEach(presets, id: \.0) { name, preset in
                    SelectionRow(name, isSelected: rule == preset) {
                        rule = preset
                    }
                }
            }
            customSection
            if rule != nil { endSection }
        }
        .navigationTitle("Repeat")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let repaired = Self.endingNoEarlier(than: start, rule)
            if repaired != rule { rule = repaired }
        }
    }

    /// A rule saved before end dates were held to the start can end earlier. The Last Day picker can't go back that
    /// far, so it would show the start while the earlier date stayed saved. Moving the end to the start makes the
    /// two the same, as moving the start past the end already does.
    static func endingNoEarlier(than start: LocalDateTime, _ rule: RecurrenceRule?) -> RecurrenceRule? {
        guard var rule, case .onDate(let last) = rule.end, last < start.localDate else { return rule }
        rule.end = .onDate(start.localDate)
        return rule
    }

    private var customSection: some View {
        Section {
            Stepper("Every \(frequency.interval)", value: interval, in: 1...999)
            Picker("Unit", selection: unit) {
                ForEach(RepeatUnit.allCases) { Text($0.title).tag($0) }
            }
            if case .weeks(_, let days) = frequency {
                WeekdayPicker(days: weekdays(days))
            }
            if case .months(_, let pattern) = frequency {
                Picker("On", selection: monthlyPattern(pattern)) {
                    ForEach(monthlyChoices(keeping: pattern), id: \.self) { choice in
                        Text(name(of: choice)).tag(choice)
                    }
                }
            }
        } header: {
            Text("Custom")
        } footer: {
            if let rule { Text(RuleDescriber.describe(rule, start: start)) }
        }
    }

    private var endSection: some View {
        Section("End") {
            Picker("Ends", selection: endChoice) {
                Text("Never").tag(EndChoice.never)
                Text("After").tag(EndChoice.afterCount)
                Text("On Date").tag(EndChoice.onDate)
            }
            if case .afterOccurrences(let count) = rule?.end {
                Stepper(count == 1 ? "1 time" : "\(count) times", value: Binding {
                    count
                } set: {
                    rule?.end = .afterOccurrences($0)
                }, in: 1...999)
            }
            if case .onDate(let date) = rule?.end {
                // Ending before the first time would leave nothing to alert.
                DatePicker("Last Day", selection: Binding {
                    date.startOfDay(in: Calendar.reminders())
                } set: {
                    rule?.end = .onDate(LocalDate($0, calendar: Calendar.reminders()))
                }, in: start.localDate.startOfDay(in: Calendar.reminders())..., displayedComponents: .date)
            }
        }
    }

    /// With no repeat chosen, the custom section shows daily, and using it turns the repeat on.
    private var frequency: RecurrenceRule.Frequency {
        rule?.frequency ?? .days(interval: 1)
    }

    private func update(_ frequency: RecurrenceRule.Frequency) {
        rule = RecurrenceRule(frequency, end: rule?.end ?? .never)
    }

    private var interval: Binding<Int> {
        Binding { frequency.interval } set: { update(frequency.with(interval: $0)) }
    }

    private var unit: Binding<RepeatUnit> {
        Binding {
            frequency.unit
        } set: {
            update(.make(unit: $0, interval: frequency.interval, start: start))
        }
    }

    private func weekdays(_ days: WeekdaySet) -> Binding<WeekdaySet> {
        Binding { days } set: { update(.weeks(interval: frequency.interval, on: $0)) }
    }

    /// The start's choices, plus the one in use if it isn't among them, such as on an imported reminder, so the
    /// picker still shows it.
    private func monthlyChoices(keeping pattern: RecurrenceRule.MonthlyPattern) -> [RecurrenceRule.MonthlyPattern] {
        let choices = RecurrenceRule.MonthlyPattern.choices(for: start)
        return choices.contains(pattern) ? choices : [pattern] + choices
    }

    private func monthlyPattern(_ pattern: RecurrenceRule.MonthlyPattern) -> Binding<RecurrenceRule.MonthlyPattern> {
        Binding { pattern } set: { update(.months(interval: frequency.interval, on: $0)) }
    }

    private var endChoice: Binding<EndChoice> {
        Binding {
            switch rule?.end ?? .never {
            case .never: .never
            case .afterOccurrences: .afterCount
            case .onDate: .onDate
            }
        } set: { choice in
            switch choice {
            case .never: rule?.end = .never
            case .afterCount: rule?.end = .afterOccurrences(10)
            case .onDate: rule?.end = .onDate(start.localDate.adding(days: 30))
            }
        }
    }

    private func name(of pattern: RecurrenceRule.MonthlyPattern) -> String {
        // The describer's sentence is "Monthly on the 2nd Tuesday".
        RuleDescriber.describe(RecurrenceRule(.months(interval: 1, on: pattern)), start: start)
            .replacingOccurrences(of: "Monthly on ", with: "")
            .capitalizedFirst
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

private struct WeekdayPicker: View {
    @Binding var days: WeekdaySet

    var body: some View {
        let names = Calendar.current.veryShortStandaloneWeekdaySymbols
        let fullNames = Calendar.current.standaloneWeekdaySymbols
        HStack(spacing: 6) {
            ForEach(orderedDays, id: \.self) { day in
                let isOn = days.contains(day)
                Button(names[day.rawValue - 1]) {
                    // A weekly rule needs a day, so the last one stays on.
                    if isOn {
                        if days.count > 1 { days.remove(day) }
                    } else {
                        days.insert(day)
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15), in: .circle)
                .foregroundStyle(isOn ? .white : .primary)
                .accessibilityLabel(fullNames[day.rawValue - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var orderedDays: [Weekday] {
        let first = Weekday(rawValue: Calendar.current.firstWeekday) ?? .sunday
        return (0..<7).map { first.advanced(by: $0) }
    }
}
