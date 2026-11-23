// MOCK: a throwaway for comparing three ways of editing a repeating reminder. Once one is chosen, delete this folder
// and the lines marked "MOCK" in RemindersView. Nothing here reads or writes the store.

import ReminderCore
import SwiftUI

enum EditOptionsMock {
    /// Kept out of UI tests, so they see the list as it really is.
    @MainActor static var isShown: Bool { !CommandLine.arguments.contains("-uiTesting") }
}

// MARK: - A pretend repeating reminder

enum MockOption: String, CaseIterable, Identifiable {
    case a = "A", b = "B", c = "C"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .a: "Card for this time, editor for the reminder"
        case .b: "One editor, two labelled parts"
        case .c: "Ask when saving"
        }
    }
}

struct MockItem: Identifiable {
    let id = UUID()
    var text: String
    var isChecked = false
}

struct MockDone: Identifiable {
    let id = UUID()
    let doneAt: Date
    let wasDue: Date
}

struct MockUpcoming: Identifiable {
    let date: Date
    /// Its set time, when this one alone was moved.
    let movedFrom: Date?
    let nag: MockNag?
    var id: Date { movedFrom ?? date }
}

/// A Nag Me setting, worded the way the real editor words it.
struct MockNag: Hashable {
    let every: Int
    let forMinutes: Int

    static let choices = [
        MockNag(every: 5, forMinutes: 60), MockNag(every: 10, forMinutes: 120), MockNag(every: 15, forMinutes: 240),
    ]

    var name: String {
        "Every \(RuleDescriber.duration(minutes: every)) for up to \(RuleDescriber.duration(minutes: forMinutes))"
    }

    var phrase: String {
        "every \(RuleDescriber.duration(minutes: every)) for up to \(RuleDescriber.duration(minutes: forMinutes))"
    }
}

/// This repeat's own Nag Me, apart from the reminder's.
enum MockNagChoice: Hashable {
    /// Whatever the reminder's Nag Me says, for every repeat.
    case followReminder
    case on(MockNag)
    case off
}

/// Every day at one time, with a short history and a checklist, held only in memory.
@MainActor @Observable
final class MockRepeat {
    let option: MockOption
    let calendar = Calendar.reminders()

    var title = ""
    var checklist: [MockItem] = []
    var isAlarm = false
    /// What the last step did, in words.
    var note = ""
    /// The time of day every repeat goes off.
    private(set) var hour = 9
    private(set) var minute = 0
    /// This repeat's set time.
    private(set) var thisTime = Date.now
    /// Where this repeat alone was moved to.
    private(set) var movedTo: Date?
    /// The reminder's own Nag Me, for every repeat.
    private(set) var everyTimeNag: MockNag?
    /// This repeat's Nag Me, when it has one of its own.
    private(set) var thisTimeNag = MockNagChoice.followReminder
    /// Newest first.
    private(set) var done: [MockDone] = []
    /// Done cleared the ticks, and nothing has been ticked since.
    private(set) var checklistWasReset = false

    init(option: MockOption) {
        self.option = option
        reset()
    }

    /// Back to how it started: the next whole hour plus one, done on each of the two days before, nothing ticked,
    /// and no nagging.
    func reset(now: Date = .now) {
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        thisTime = hourStart.addingTimeInterval(2 * 3_600)
        let parts = calendar.dateComponents([.hour, .minute], from: thisTime)
        hour = parts.hour ?? 9
        minute = parts.minute ?? 0
        movedTo = nil
        everyTimeNag = nil
        thisTimeNag = .followReminder
        done = (1...2).map { daysAgo in
            let due = calendar.date(byAdding: .day, value: -daysAgo, to: thisTime) ?? thisTime
            return MockDone(doneAt: due.addingTimeInterval(Double(5 - daysAgo) * 60), wasDue: due)
        }
        isAlarm = false
        checklistWasReset = false
        switch option {
        case .a:
            title = "Take vitamins"
            checklist = [MockItem(text: "Vitamin D"), MockItem(text: "Omega-3")]
        case .b:
            title = "Water the plants"
            checklist = [MockItem(text: "Balcony"), MockItem(text: "Kitchen")]
        case .c:
            title = "Team stand-up"
            checklist = [MockItem(text: "Read yesterday's notes"), MockItem(text: "Share an update")]
        }
        note = introduction
    }

    private var introduction: String {
        switch option {
        case .a:
            "This card is about one repeat only: \(name(thisTime)). Moving it, setting its Nag Me or tapping Done changes just this one, and the repeats after it stay as they are. To change the reminder itself, for every repeat, tap Edit Repeating Reminder."
        case .b:
            "Option B keeps this card as it is today: moving it or tapping Done changes just this repeat. Tap Edit Reminder to see the editor split into This Time and Every Time, each with its own Nag Me."
        case .c:
            "Option C keeps this card as it is today: moving it or tapping Done changes just this repeat. Tap Edit Reminder to see one editor for one-off and repeating reminders, where Save asks which repeats you mean when you change the time or Nag Me."
        }
    }

    // MARK: Times

    /// When this repeat goes off: where it was moved to, if it was.
    var effectiveThisTime: Date { movedTo ?? thisTime }

    /// The repeat after this one, at its set time. This one can't be moved onto or past it.
    var followingTime: Date { time(onDayAfter: thisTime) }

    func upcoming(_ count: Int = 3) -> [MockUpcoming] {
        var result = [MockUpcoming(date: effectiveThisTime, movedFrom: movedTo == nil ? nil : thisTime, nag: effectiveNag)]
        var day = thisTime
        while result.count < count {
            day = time(onDayAfter: day)
            result.append(MockUpcoming(date: day, movedFrom: nil, nag: everyTimeNag))
        }
        return result
    }

    private func time(onDayAfter date: Date) -> Date {
        let next = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: next) ?? next
    }

    /// "Today, 19:00", the way the app names a time.
    func name(_ date: Date) -> String {
        "\(RelativeDatePicker.dayName(date, calendar: calendar)), \(clock(date))"
    }

    func clock(_ date: Date) -> String {
        RelativeDatePicker.timeName(date, calendar: calendar)
    }

    /// The time of day every repeat goes off, such as "19:00".
    var timeOfDay: String {
        clock(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: thisTime) ?? thisTime)
    }

    /// What the list and the card say under the title.
    var subtitle: String {
        var parts = [name(effectiveThisTime)]
        if movedTo != nil { parts.append("moved from \(clock(thisTime))") }
        switch thisTimeNag {
        case .followReminder: break
        case .on: parts.append("nags this time")
        case .off: parts.append("no nag this time")
        }
        parts.append("Every day")
        return parts.joined(separator: " · ")
    }

    // MARK: Nagging

    /// What this repeat really nags with.
    var effectiveNag: MockNag? {
        switch thisTimeNag {
        case .followReminder: everyTimeNag
        case .on(let nag): nag
        case .off: nil
        }
    }

    /// When this repeat's nags go off: one every so often after its time, until they run out or the next repeat comes.
    var nagTimes: [Date] {
        guard let nag = effectiveNag else { return [] }
        let step = TimeInterval(nag.every * 60)
        let end = effectiveThisTime.addingTimeInterval(TimeInterval(nag.forMinutes * 60))
        var times: [Date] = []
        var next = effectiveThisTime.addingTimeInterval(step)
        while next <= end, next < followingTime {
            times.append(next)
            next = next.addingTimeInterval(step)
        }
        return times
    }

    var nagSummary: String {
        let times = nagTimes
        guard let last = times.last else {
            return thisTimeNag == .off ? "None. Turned off for this repeat only." : "None."
        }
        let shown = times.prefix(3).map(clock).joined(separator: ", ")
        let more = times.count > 3 ? " … \(times.count) in all, the last at \(clock(last))" : ""
        let source = thisTimeNag == .followReminder ? "From the reminder's Nag Me." : "Set for this repeat only."
        return "\(shown)\(more). \(source)"
    }

    /// Picking what the reminder already does is the same as following it.
    func setThisTimeNag(_ choice: MockNagChoice) {
        switch choice {
        case .on(let nag) where nag == everyTimeNag: thisTimeNag = .followReminder
        case .off where everyTimeNag == nil: thisTimeNag = .followReminder
        default: thisTimeNag = choice
        }
    }

    /// The reminder's Nag Me. This repeat keeps a setting of its own unless `clearingThisTime`.
    func setEveryTimeNag(_ nag: MockNag?, clearingThisTime: Bool = false) {
        everyTimeNag = nag
        setThisTimeNag(clearingThisTime ? .followReminder : thisTimeNag)
    }

    // MARK: Changes

    /// Moves just this repeat. Back at its set time, it's no longer moved.
    func move(to date: Date) {
        movedTo = abs(date.timeIntervalSince(thisTime)) < 60 ? nil : date
    }

    /// This repeat goes into Done, its checklist starts again, and the next repeat comes up, following the reminder's
    /// Nag Me.
    func markDone(now: Date = .now) {
        done.insert(MockDone(doneAt: now, wasDue: thisTime), at: 0)
        for index in checklist.indices { checklist[index].isChecked = false }
        checklistWasReset = true
        thisTime = followingTime
        movedTo = nil
        thisTimeNag = .followReminder
    }

    /// A new time for every repeat from this one on, or only for the ones after it while this one keeps its own move.
    func changeEveryTime(to when: Date, keepingThisOne: Bool = false) {
        let parts = calendar.dateComponents([.hour, .minute], from: when)
        hour = parts.hour ?? hour
        minute = parts.minute ?? minute
        guard !keepingThisOne else { return }
        thisTime = when
        movedTo = nil
        thisTimeNag = .followReminder
    }

    func toggle(_ item: MockItem) {
        guard let index = checklist.firstIndex(where: { $0.id == item.id }) else { return }
        checklist[index].isChecked.toggle()
        checklistWasReset = false
    }

    // MARK: Words for what happened

    func movedNote(from old: Date) -> String {
        guard movedTo != nil else {
            return "This repeat is back at its set time, \(name(thisTime))."
        }
        let nags = effectiveNag == nil ? "" : " Its nags move with it."
        return "Only this repeat moved, from \(name(old)) to \(name(effectiveThisTime)).\(nags) The repeats after it stay at \(timeOfDay)."
    }

    func doneNote(wasDue: Date, hadOwnNag: Bool) -> String {
        var note = "The \(name(wasDue)) repeat is done and listed in Done. Its checklist is unticked, so \(name(thisTime)) starts fresh."
        if hadOwnNag { note += " Its own Nag Me ended with it, so the next repeat follows the reminder's." }
        return note
    }

    var thisTimeNagNote: String {
        let reminders = everyTimeNag?.phrase ?? "off"
        return switch thisTimeNag {
        case .on(let nag):
            "Only this repeat nags, \(nag.phrase), starting after \(clock(effectiveThisTime)). The repeats after it follow the reminder's Nag Me (\(reminders))."
        case .off:
            "This repeat won't nag. The repeats after it still nag \(reminders)."
        case .followReminder:
            "This repeat follows the reminder's Nag Me (\(reminders))."
        }
    }

    var everyTimeNagNote: String {
        var note = everyTimeNag.map { "Every repeat now nags \($0.phrase)." } ?? "Every repeat stops nagging."
        if thisTimeNag != .followReminder { note += " This repeat keeps its own Nag Me." }
        return note
    }

    func everyTimeNote(previous: Date, replacedMove: Date?, replacedNag: Bool) -> String {
        var note = "Every repeat from \(RelativeDatePicker.dayName(thisTime, calendar: calendar)) on is now at \(timeOfDay). The \(done.count) done ones stay in Done."
        if calendar.startOfDay(for: thisTime) > calendar.startOfDay(for: previous) {
            note += " The reminder now picks up from \(RelativeDatePicker.dayName(thisTime, calendar: calendar)), so the repeats before it are skipped."
        }
        if let replacedMove {
            note += " This repeat's own move to \(clock(replacedMove)) was replaced by the new time."
        }
        if replacedNag {
            note += " Its own Nag Me went with the old time, so it follows the reminder's now."
        }
        return note
    }
}

// MARK: - The three rows at the top of the list

struct EditOptionsMockSection: View {
    @State private var mocks: [MockOption: MockRepeat] = Dictionary(
        uniqueKeysWithValues: MockOption.allCases.map { ($0, MockRepeat(option: $0)) })
    @State private var shown: MockOption?

    var body: some View {
        Section {
            ForEach(MockOption.allCases) { option in
                if let mock = mocks[option] {
                    Button {
                        shown = option
                    } label: {
                        MockRow(mock: mock)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Editing Options (Mock)")
        } footer: {
            Text("Pretend reminders, not saved anywhere. Each one shows a different way of editing a repeating reminder.")
        }
        .sheet(item: $shown) { option in
            if let mock = mocks[option] {
                MockCard(mock: mock)
            }
        }
    }
}

private struct MockRow: View {
    let mock: MockRepeat

    var body: some View {
        let ticked = mock.checklist.filter(\.isChecked).count
        HStack(spacing: 12) {
            Image(systemName: "circle")
                .font(.title2)
                .foregroundStyle(Theme.Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(mock.title)
                Text(mock.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Option \(mock.option.rawValue): \(mock.option.name)")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.Palette.accent)
            }
            Spacer(minLength: 0)
            Label("\(ticked)/\(mock.checklist.count)", systemImage: "checklist")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The card, as the list's pop-up

private struct MockCard: View {
    let mock: MockRepeat

    /// The time chosen on the card so far, nil until the chips or buttons are touched.
    @State private var picked: Date?
    /// The Nag Me chosen on the card so far (option A only), nil until it's touched.
    @State private var pickedNag: MockNagChoice?
    @State private var openedAt = Date.now
    @State private var editsReminder = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                MockNote(option: mock.option, text: mock.note)
                header
                checklist
                VStack(spacing: 12) {
                    RelativeDatePicker(
                        title: "Remind at", selection: selection, range: openedAt...latest, calendar: mock.calendar)
                    ShiftButtons { shift in
                        let date = ReminderActions.applying(shift, to: shown, calendar: mock.calendar)
                        return date > .now && date < mock.followingTime
                    } onShift: { shift in
                        picked = ReminderActions.applying(shift, to: shown, calendar: mock.calendar)
                    }
                    if mock.option == .a {
                        nagRow
                        Text("Everything here is for this time only.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                mainButton
                Button(mock.option == .a ? "Edit Repeating Reminder" : "Edit Reminder", systemImage: "pencil") {
                    editsReminder = true
                }
                MockResult(mock: mock)
                Button("Reset Mock", systemImage: "arrow.counterclockwise") {
                    picked = nil
                    pickedNag = nil
                    openedAt = .now
                    mock.reset()
                }
                .font(.footnote)
            }
            .padding()
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $editsReminder) {
            switch mock.option {
            case .a: MockEditorA(mock: mock)
            case .b: MockEditorB(mock: mock)
            case .c: MockEditorC(mock: mock)
            }
        }
        // An editor changed it, so a pick made here earlier no longer fits.
        .onChange(of: mock.effectiveThisTime) { picked = nil }
        .onChange(of: mock.thisTimeNag) { pickedNag = nil }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.badge.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(mock.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text(mock.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 12)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(mock.checklist) { item in
                Button {
                    mock.toggle(item)
                } label: {
                    Label {
                        Text(item.text)
                            .foregroundStyle(.primary)
                            .strikethrough(item.isChecked)
                    } icon: {
                        Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// This repeat's own Nag Me, on A's card.
    private var nagRow: some View {
        HStack {
            Text("Nag Me")
            Spacer(minLength: 8)
            Picker("Nag Me", selection: Binding { pickedNag ?? mock.thisTimeNag } set: { pickedNag = $0 }) {
                Text("Same as Every Repeat (\(mock.everyTimeNag?.name ?? "Off"))").tag(MockNagChoice.followReminder)
                ForEach(MockNag.choices, id: \.self) { nag in
                    Text(nag.name).tag(MockNagChoice.on(nag))
                }
                if mock.everyTimeNag != nil {
                    Text("Don't Nag This Time").tag(MockNagChoice.off)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private var shown: Date { picked ?? mock.effectiveThisTime }

    private var latest: Date { max(openedAt, mock.followingTime.addingTimeInterval(-60)) }

    private var selection: Binding<Date> {
        Binding { shown } set: { picked = min(max($0, openedAt), latest) }
    }

    private var timeChanged: Bool {
        picked.map { abs($0.timeIntervalSince(mock.effectiveThisTime)) >= 60 } ?? false
    }

    private var nagChanged: Bool {
        pickedNag.map { $0 != mock.thisTimeNag } ?? false
    }

    private var mainButton: some View {
        Button {
            Haptics.done()
            if timeChanged || nagChanged {
                var said: [String] = []
                if timeChanged, let picked {
                    let old = mock.effectiveThisTime
                    mock.move(to: picked)
                    said.append(mock.movedNote(from: old))
                }
                if nagChanged, let pickedNag {
                    mock.setThisTimeNag(pickedNag)
                    said.append(mock.thisTimeNagNote)
                }
                mock.note = (said + ["In the app, the card closes here."]).joined(separator: " ")
            } else {
                let wasDue = mock.thisTime
                let hadOwnNag = mock.thisTimeNag != .followReminder
                mock.markDone()
                mock.note = mock.doneNote(wasDue: wasDue, hadOwnNag: hadOwnNag) + " In the app, the card closes here."
            }
            picked = nil
            pickedNag = nil
        } label: {
            Text(timeChanged || nagChanged ? "Save" : "Done")
                .frame(maxWidth: .infinity)
                .contentTransition(.identity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

// MARK: - A: the editor is for the reminder, every repeat

private struct MockEditorA: View {
    let mock: MockRepeat
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var when: Date
    @State private var isAlarm: Bool
    @State private var everyNag: MockNag?
    @State private var openedAt = Date.now

    init(mock: MockRepeat) {
        self.mock = mock
        _title = State(initialValue: mock.title)
        _when = State(initialValue: mock.thisTime)
        _isAlarm = State(initialValue: mock.isAlarm)
        _everyNag = State(initialValue: mock.everyTimeNag)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MockNote(option: .a, text: "This screen changes the reminder itself, so everything here applies to every repeat from \(mock.name(mock.thisTime)) on. When shows that repeat, not the day the reminder was first set. Nag Me here is for every repeat too: to nag just one repeat, set it on that repeat's card. For a one-off reminder, this screen has one When row with the hour and day buttons under it.")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    Label("Changes here apply to every repeat from \(mock.name(mock.thisTime)). Done ones stay in Done.", systemImage: "repeat")
                        .font(.subheadline)
                }
                Section {
                    TextField("Title", text: $title)
                }
                Section {
                    RelativeDatePicker(title: "When", selection: $when, range: whenRange(from: openedAt), calendar: mock.calendar)
                    LabeledContent("Repeat", value: "Every day")
                }
                MockAlertSection(isAlarm: $isAlarm)
                Section {
                    MockNagPicker(title: "Nag Me", nag: $everyNag)
                } footer: {
                    Text(mock.thisTimeNag == .followReminder
                        ? "For every repeat. To nag just one repeat, set Nag Me on its card."
                        : "For every repeat. \(mock.name(mock.thisTime)) has its own Nag Me, set on its card, and keeps it.")
                }
            }
            .navigationTitle("Edit Repeating Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
    }

    private func save() {
        var said = savedOtherFields(of: mock, title: title, isAlarm: isAlarm)
        let hadOwnNag = mock.thisTimeNag != .followReminder
        if abs(when.timeIntervalSince(mock.thisTime)) >= 60 {
            let previous = mock.thisTime
            let replacedMove = mock.movedTo
            mock.changeEveryTime(to: when)
            said.insert(mock.everyTimeNote(previous: previous, replacedMove: replacedMove, replacedNag: hadOwnNag), at: 0)
        }
        if everyNag != mock.everyTimeNag {
            mock.setEveryTimeNag(everyNag)
            said.append(mock.everyTimeNagNote)
        }
        mock.note = said.isEmpty ? "Nothing changed, so Save left the reminder as it was." : said.joined(separator: " ")
        dismiss()
    }
}

// MARK: - B: one editor, two labelled parts

private struct MockEditorB: View {
    let mock: MockRepeat
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var moveTo: Date
    @State private var thisNag: MockNagChoice
    @State private var when: Date
    @State private var isAlarm: Bool
    @State private var everyNag: MockNag?
    @State private var openedAt = Date.now

    init(mock: MockRepeat) {
        self.mock = mock
        _title = State(initialValue: mock.title)
        _moveTo = State(initialValue: mock.effectiveThisTime)
        _thisNag = State(initialValue: mock.thisTimeNag)
        _when = State(initialValue: mock.thisTime)
        _isAlarm = State(initialValue: mock.isAlarm)
        _everyNag = State(initialValue: mock.everyTimeNag)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MockNote(option: .b, text: "One editor in two parts. This Time changes only the repeat at \(mock.name(mock.thisTime)). Every Time changes the reminder itself, for every repeat from then on. Each part has its own Nag Me row. One Save keeps both. For a one-off reminder, only a When row with the hour and day buttons would show.")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    RelativeDatePicker(title: "Move to", selection: moveSelection, range: openedAt...latestMove, calendar: mock.calendar)
                    ShiftButtons { shift in
                        let date = ReminderActions.applying(shift, to: moveTo, calendar: mock.calendar)
                        return date > .now && date < mock.followingTime
                    } onShift: { shift in
                        moveTo = ReminderActions.applying(shift, to: moveTo, calendar: mock.calendar)
                    }
                    Picker("Nag Me", selection: $thisNag) {
                        Text("Same as Every Time").tag(MockNagChoice.followReminder)
                        ForEach(MockNag.choices, id: \.self) { nag in
                            Text(nag.name).tag(MockNagChoice.on(nag))
                        }
                        if everyNag != nil {
                            Text("Don't Nag This Time").tag(MockNagChoice.off)
                        }
                    }
                    Button("Mark This Time Done", systemImage: "checkmark.circle") {
                        Haptics.done()
                        let wasDue = mock.thisTime
                        let hadOwnNag = mock.thisTimeNag != .followReminder
                        mock.markDone()
                        mock.note = "Marked done from the editor's This Time part. " + mock.doneNote(wasDue: wasDue, hadOwnNag: hadOwnNag)
                        dismiss()
                    }
                } header: {
                    Text("This Time · \(mock.name(mock.thisTime))")
                } footer: {
                    Text("Changes here: this time only.")
                }
                Section {
                    TextField("Title", text: $title)
                    RelativeDatePicker(title: "When", selection: $when, range: whenRange(from: openedAt), calendar: mock.calendar)
                    LabeledContent("Repeat", value: "Every day")
                    MockNagPicker(title: "Nag Me", nag: $everyNag)
                } header: {
                    Text("Every Time")
                } footer: {
                    Text("Changes here: every repeat from \(mock.name(mock.thisTime)).")
                }
                MockAlertSection(isAlarm: $isAlarm)
            }
            .navigationTitle("Edit Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
    }

    private var latestMove: Date { max(openedAt, mock.followingTime.addingTimeInterval(-60)) }

    private var moveSelection: Binding<Date> {
        Binding { moveTo } set: { moveTo = min(max($0, openedAt), latestMove) }
    }

    private func save() {
        var said = savedOtherFields(of: mock, title: title, isAlarm: isAlarm)
        let renagsEvery = everyNag != mock.everyTimeNag
        let renagsThis = thisNag != mock.thisTimeNag
        let moves = abs(moveTo.timeIntervalSince(mock.effectiveThisTime)) >= 60
        let retimes = abs(when.timeIntervalSince(mock.thisTime)) >= 60
        // The reminder's Nag Me first, so this repeat's own choice is weighed against the new one.
        if renagsEvery { mock.setEveryTimeNag(everyNag) }
        if renagsThis { mock.setThisTimeNag(thisNag) }
        if moves {
            let old = mock.effectiveThisTime
            mock.move(to: moveTo)
            said.append(mock.movedNote(from: old))
        }
        if retimes {
            if moves || renagsThis {
                // Something was just set for this repeat, so the new time starts with the one after it.
                mock.changeEveryTime(to: when, keepingThisOne: true)
                said.append("The repeats after this one are now at \(mock.timeOfDay). This one keeps what was set for it.")
            } else {
                let previous = mock.thisTime
                let replacedMove = mock.movedTo
                let replacedNag = mock.thisTimeNag != .followReminder
                mock.changeEveryTime(to: when)
                said.append(mock.everyTimeNote(previous: previous, replacedMove: replacedMove, replacedNag: replacedNag))
            }
        }
        if renagsThis { said.append(mock.thisTimeNagNote) }
        if renagsEvery { said.append(mock.everyTimeNagNote) }
        if (moves && retimes) || (renagsThis && renagsEvery) {
            said.append("This screen has two time rows and two Nag Me rows, one of each for this repeat and for all of them, which is easy to mix up.")
        }
        mock.note = said.isEmpty ? "Nothing changed, so Save left the reminder as it was." : said.joined(separator: " ")
        dismiss()
    }
}

// MARK: - C: one editor, and Save asks

private struct MockEditorC: View {
    let mock: MockRepeat
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var when: Date
    @State private var isAlarm: Bool
    @State private var nag: MockNag?
    @State private var openedAt = Date.now
    @State private var asksWhich = false

    init(mock: MockRepeat) {
        self.mock = mock
        _title = State(initialValue: mock.title)
        _when = State(initialValue: mock.effectiveThisTime)
        _isAlarm = State(initialValue: mock.isAlarm)
        _nag = State(initialValue: mock.effectiveNag)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MockNote(option: .c, text: "The same editor as for a one-off reminder. When and Nag Me show this repeat, \(mock.name(mock.effectiveThisTime)). Change either and Save asks whether you mean just this repeat or every repeat from now on. The title and alert always change every repeat.")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    TextField("Title", text: $title)
                }
                Section {
                    RelativeDatePicker(title: "When", selection: $when, range: whenRange(from: openedAt), calendar: mock.calendar)
                    LabeledContent("Repeat", value: "Every day")
                }
                MockAlertSection(isAlarm: $isAlarm)
                Section {
                    MockNagPicker(title: "Nag Me", nag: $nag)
                } footer: {
                    if mock.thisTimeNag != .followReminder {
                        Text("This repeat has its own Nag Me, so that's what this row shows. The other repeats follow the reminder's (\(mock.everyTimeNag?.phrase ?? "off")).")
                    }
                }
            }
            .navigationTitle("Edit Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .confirmationDialog("\(mock.title) repeats.", isPresented: $asksWhich, titleVisibility: .visible) {
                Button("Change Just This Time") { saveJustThisTime() }
                Button("Change Every Time From Now") { saveEveryTime() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(changes)
            }
        }
    }

    private var retimes: Bool { abs(when.timeIntervalSince(mock.effectiveThisTime)) >= 60 }
    private var renags: Bool { nag != mock.effectiveNag }

    /// What the question is about, such as "New time: Today, 21:00. Nag Me: every 5 min for up to 1 hr."
    private var changes: String {
        var parts: [String] = []
        if retimes { parts.append("New time: \(mock.name(when)).") }
        if renags { parts.append("Nag Me: \(nag?.phrase ?? "off").") }
        return parts.joined(separator: " ")
    }

    private func save() {
        guard !retimes, !renags else {
            asksWhich = true
            return
        }
        let said = savedOtherFields(of: mock, title: title, isAlarm: isAlarm)
        mock.note = said.isEmpty
            ? "Nothing changed, so Save left the reminder as it was."
            : (said + ["Changes like these apply to every repeat, so Save didn't ask. Only a new time or Nag Me asks which repeats you mean."]).joined(separator: " ")
        dismiss()
    }

    private func saveJustThisTime() {
        var said = savedOtherFields(of: mock, title: title, isAlarm: isAlarm)
        if renags {
            mock.setThisTimeNag(nag.map { .on($0) } ?? .off)
            said.insert(mock.thisTimeNagNote, at: 0)
        }
        if retimes {
            if when > .now && when < mock.followingTime {
                let old = mock.effectiveThisTime
                mock.move(to: when)
                said.insert(mock.movedNote(from: old), at: 0)
            } else {
                said.insert("Just This Time can only move this repeat to before the next one, \(mock.name(mock.followingTime)), so the time didn't change. The real app would have to grey this choice out or say why.", at: 0)
            }
        }
        mock.note = said.joined(separator: " ")
        dismiss()
    }

    private func saveEveryTime() {
        var said = savedOtherFields(of: mock, title: title, isAlarm: isAlarm)
        // A new Nag Me for every repeat takes the place of this repeat's own, so only a time change can drop one.
        let dropsOwnNag = !renags && mock.thisTimeNag != .followReminder
        let changesTime = retimes
        if renags {
            mock.setEveryTimeNag(nag, clearingThisTime: true)
            said.insert(mock.everyTimeNagNote, at: 0)
        }
        if changesTime {
            let previous = mock.thisTime
            let replacedMove = mock.movedTo
            mock.changeEveryTime(to: when)
            said.insert(mock.everyTimeNote(previous: previous, replacedMove: replacedMove, replacedNag: dropsOwnNag), at: 0)
        }
        mock.note = said.joined(separator: " ")
        dismiss()
    }
}

// MARK: - Pieces the three share

/// The Alert row, as the real editor has it.
private struct MockAlertSection: View {
    @Binding var isAlarm: Bool

    var body: some View {
        Section {
            Picker("Alert", selection: $isAlarm) {
                Text("Notification").tag(false)
                Text("Alarm").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

/// A Nag Me row: off, or one of a few settings.
private struct MockNagPicker: View {
    let title: String
    @Binding var nag: MockNag?

    var body: some View {
        Picker(title, selection: $nag) {
            Text("Off").tag(MockNag?.none)
            ForEach(MockNag.choices, id: \.self) { choice in
                Text(choice.name).tag(MockNag?.some(choice))
            }
        }
    }
}

/// The times When can be set to: from now to a year ahead.
private func whenRange(from now: Date) -> ClosedRange<Date> {
    now...now.addingTimeInterval(366 * 86_400)
}

/// Saves the title and alert, which always apply to every repeat, and says what changed.
@MainActor private func savedOtherFields(of mock: MockRepeat, title: String, isAlarm: Bool) -> [String] {
    var said: [String] = []
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed != mock.title {
        mock.title = trimmed
        said.append("The new title shows on every repeat, the ones in Done included.")
    }
    if isAlarm != mock.isAlarm {
        mock.isAlarm = isAlarm
        said.append(isAlarm ? "Every repeat now rings as an alarm." : "Every repeat now arrives as a notification.")
    }
    return said
}

/// What the mock-up is showing at this step. Tinted, and marked MOCK, so it's plainly not part of the design.
private struct MockNote: View {
    let option: MockOption
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("MOCK")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.Palette.accent, in: .capsule)
                        .foregroundStyle(Theme.Palette.onColor)
                    Text("What's happening · Option \(option.rawValue)")
                        .font(.subheadline.bold())
                }
                Text(text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Fill.accentWash, in: .rect(cornerRadius: 14))
    }
}

/// Where the pretend reminder stands: what's coming, its nags, what's done and what's ticked.
private struct MockResult: View {
    let mock: MockRepeat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Result")
                .font(.headline)
            part("Next repeats") {
                ForEach(mock.upcoming()) { item in
                    Text(line(for: item))
                }
            }
            part("This repeat's nags") {
                Text(mock.nagSummary)
            }
            part("Done") {
                ForEach(mock.done) { entry in
                    Text("Done \(mock.name(entry.doneAt)) · was due \(mock.name(entry.wasDue))")
                }
            }
            part("Checklist") {
                Text(mock.checklist.map { "\($0.isChecked ? "☑︎" : "☐") \($0.text)" }.joined(separator: "   "))
                if mock.checklistWasReset {
                    Text("Unticked by Done, ready for \(mock.name(mock.thisTime)).")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Fill.chip, in: .rect(cornerRadius: 14))
    }

    private func line(for item: MockUpcoming) -> String {
        var parts = [mock.name(item.date)]
        if let from = item.movedFrom { parts.append("moved from \(mock.clock(from))") }
        if let nag = item.nag { parts.append("nags every \(RuleDescriber.duration(minutes: nag.every))") }
        return parts.joined(separator: " · ")
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            content()
        }
    }
}
