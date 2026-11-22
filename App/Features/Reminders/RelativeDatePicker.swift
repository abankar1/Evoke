import SwiftUI

/// A date and time picker whose date reads Today, Yesterday or Tomorrow when it's one of those. The system's compact
/// picker always shows the date itself, so the date here is a chip of our own that opens a calendar underneath, next
/// to the system's time chip.
struct RelativeDatePicker: View {
    let title: String
    @Binding var selection: Date
    var range: ClosedRange<Date>? = nil
    var calendar: Calendar = .current

    @State private var showsCalendar = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Button {
                    // The calendar opens under the row, where a keyboard left up from the title would cover it.
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    withAnimation { showsCalendar.toggle() }
                } label: {
                    Text(Self.dayName(selection, calendar: calendar))
                        .foregroundStyle(showsCalendar ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemFill), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) date")
                .accessibilityValue(Self.dayName(selection, calendar: calendar))
                .accessibilityHint(showsCalendar ? "Hides the calendar" : "Shows a calendar")
                timePicker
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("\(title) time")
            }
            if showsCalendar {
                datePicker
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .transition(.opacity)
            }
        }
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
