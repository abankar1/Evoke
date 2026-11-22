import SwiftUI

/// A time and date picker whose date reads Today, Yesterday or Tomorrow when it's one of those. The system's compact
/// picker always shows the date itself, so both chips here are our own: the time opens wheels underneath and the date
/// a calendar. It reads "Remind at 14:22 Today".
struct RelativeDatePicker: View {
    let title: String
    @Binding var selection: Date
    var range: ClosedRange<Date>? = nil
    var calendar: Calendar = .current

    /// Which chip is open, with its wheels or calendar showing underneath.
    @State private var open: Part?

    private enum Part { case time, date }

    /// Two pieces rather than one: the chips, then whatever they open. In a Form each is a row of its own, so the
    /// chips stay exactly where they are while the wheels or calendar come and go underneath. Anywhere else, put it
    /// in a stack.
    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            // Both chips are drawn the same way, so they always match in size and shade.
            chip(.time, text: Self.timeName(selection, calendar: calendar), hint: "the time wheels")
                .monospacedDigit()
            chip(.date, text: Self.dayName(selection, calendar: calendar), hint: "a calendar")
        }
        // A tick for each day picked in the calendar, like the wheels give for the time. Only while the calendar is
        // open, so the hour and day buttons, which have their own tap, don't give two.
        .sensoryFeedback(.selection, trigger: calendar.startOfDay(for: selection)) { _, _ in open == .date }
        switch open {
        case .time:
            timePicker
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .transition(.opacity)
        case .date:
            datePicker
                .datePickerStyle(.graphical)
                .labelsHidden()
                .transition(.opacity)
        case nil:
            EmptyView()
        }
    }

    private func chip(_ part: Part, text: String, hint: String) -> some View {
        Button {
            // What opens goes under the row, where a keyboard left up from the title would cover it.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            withAnimation { open = open == part ? nil : part }
        } label: {
            Text(text)
                .themeChip(isActive: open == part)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(part == .time ? "time" : "date")")
        .accessibilityValue(text)
        .accessibilityHint(open == part ? "Hides \(hint)" : "Shows \(hint)")
    }

    @ViewBuilder private var timePicker: some View {
        if let range {
            DatePicker(title, selection: $selection, in: range, displayedComponents: .hourAndMinute)
        } else {
            DatePicker(title, selection: $selection, displayedComponents: .hourAndMinute)
        }
    }

    @ViewBuilder private var datePicker: some View {
        if let range {
            DatePicker(title, selection: $selection, in: range, displayedComponents: .date)
        } else {
            DatePicker(title, selection: $selection, displayedComponents: .date)
        }
    }

    /// The time, written the way this device writes times.
    static func timeName(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// Today, Yesterday or Tomorrow, or the date written out, such as "Nov 25, 2026".
    static func dayName(_ date: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
