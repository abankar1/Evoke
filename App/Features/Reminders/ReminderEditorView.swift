import EvokeCore
import SwiftData
import SwiftUI

/// The essentials up front, with everything else out of the way under More Options.
struct ReminderEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReminderStore.self) private var store
    @Environment(AlertCoordinator.self) private var coordinator
    @Query(sort: \CategoryItem.sortOrder) private var categoryItems: [CategoryItem]

    let spec: ReminderSpec
    let isNew: Bool
    /// Where it starts from: for a repeating reminder, the repeat it's on, so everything here applies from there.
    let editStart: ReminderActions.EditStart?

    @State private var draft: ReminderDraft
    @State private var showsMoreOptions: Bool
    /// The pre-alarms it opened with, which stay listed even once they're turned off.
    private let openingPreAlarms: [Int]
    @State private var confirmsDelete = false
    @FocusState private var isTitleFocused: Bool

    init(spec: ReminderSpec, isNew: Bool, editStart: ReminderActions.EditStart? = nil) {
        self.spec = spec
        self.isNew = isNew
        self.editStart = editStart
        var draft = ReminderDraft(spec: spec, calendar: Calendar.reminders(), shownFrom: editStart?.trigger)
        if isNew { draft.hasTime = true }
        _draft = State(initialValue: draft)
        openingPreAlarms = draft.preAlarmMinutes
        _showsMoreOptions = State(initialValue: Self.hasMoreOptions(draft))
    }

    /// A saved reminder that repeats. Its editor is about the reminder itself, every repeat; one repeat is moved or
    /// marked done on its card.
    private var isRepeating: Bool {
        guard !isNew, case .time(let trigger) = spec.trigger else { return false }
        return trigger.recurrence != nil
    }

    private static func hasMoreOptions(_ draft: ReminderDraft) -> Bool {
        !draft.preAlarmMinutes.isEmpty || draft.nag != nil || draft.dayMinder != nil || draft.categoryID != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if showsEveryRepeatNote { everyRepeatSection }
                titleSection
                whenSection
                alertSection
                moreOptionsSection
                if !isNew { deleteSection }
            }
            // Here rather than on the picker, whose pieces are separate rows and would each run it.
            .onChange(of: draft.when) { old, new in
                draft.moveStart(from: LocalDateTime(old, calendar: store.calendar), to: LocalDateTime(new, calendar: store.calendar))
            }
            .navigationTitle(isNew ? "New Reminder" : isRepeating ? "Repeating Reminder" : "Edit Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
            .onAppear {
                if isNew && draft.title.isEmpty { isTitleFocused = true }
            }
        }
    }

    /// While it's still a repeating reminder with a time, opened at the repeat it's on.
    private var showsEveryRepeatNote: Bool {
        editStart?.occurrence != nil && draft.timing == .time && draft.recurrence != nil
    }

    /// Says up front that this is the reminder itself, not one repeat of it.
    @ViewBuilder private var everyRepeatSection: some View {
        if let occurrence = editStart?.occurrence {
            let from = Self.name(occurrence.date(in: store.calendar), calendar: store.calendar)
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Changes here apply to every repeat from \(from). Done ones stay in Done.")
                        if let movedTo = editStart?.movedTo {
                            Text("This time alone goes off at \(Self.name(movedTo, calendar: store.calendar)). A new time here replaces that.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "repeat")
                        .foregroundStyle(Theme.Palette.accent)
                }
                .font(.subheadline)
            }
        }
    }

    /// "Today, 09:00", as the time and date chips write it.
    private static func name(_ date: Date, calendar: Calendar) -> String {
        "\(RelativeDatePicker.dayName(date, calendar: calendar)), \(RelativeDatePicker.timeName(date, calendar: calendar))"
    }

    private var titleSection: some View {
        Section {
            TextField("Title", text: $draft.title, axis: .vertical)
                .focused($isTitleFocused)
                .submitLabel(.done)
                .accessibilityLabel("Title")
                // A field that wraps takes Return as a new line, but a title is one line that's finished.
                .onChange(of: draft.title) { _, title in
                    guard title.contains(where: \.isNewline) else { return }
                    draft.title = title.filter { !$0.isNewline }
                    isTitleFocused = false
                }
            NotesEditor(notes: $draft.notes, newItem: $draft.newChecklistItem)
        }
    }

    private var whenSection: some View {
        Section {
            Picker("Remind Me", selection: $draft.timing.animation()) {
                ForEach(ReminderDraft.Timing.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch draft.timing {
            case .time:
                // Its rows: the chips, and the wheels or calendar under them while one is open.
                RelativeDatePicker(title: "When", selection: $draft.when, calendar: store.calendar)
                if draft.recurrence == nil {
                    // A one-off has just the one time, so the quick steps move it here. A repeating reminder moves
                    // one repeat on its card instead.
                    ShiftButtons { shift in
                        Self.canShift(draft.when, by: shift, calendar: store.calendar)
                    } onShift: { shift in
                        draft.when = ReminderActions.applying(shift, to: draft.when, calendar: store.calendar)
                    }
                }
                NavigationLink {
                    RepeatEditorView(rule: $draft.recurrence, start: start)
                } label: {
                    LabeledContent("Repeat", value: draft.recurrence == nil ? "Never" : RuleDescriber.describe(draft.recurrence, start: start))
                }
            case .place:
                NavigationLink {
                    PlacePickerView(place: $draft.place)
                } label: {
                    LabeledContent("Place", value: draft.place?.placeName ?? "Choose")
                }
            case .none:
                EmptyView()
            }
        } footer: {
            if draft.timing == .place {
                if coordinator.locationAccess == .denied {
                    Text("Location access is off for Evoke in Settings, so this can't alert you until it's on.")
                } else {
                    Text("Places arrive as notifications, and iOS watches about 20 at a time.")
                }
            }
        }
    }

    private var alertSection: some View {
        Section {
            // Before iOS 26.1 there are no alarms, so nothing to choose.
            if draft.timing == .time, AlarmSupport.isAvailable {
                Picker("Alert", selection: $draft.alertStyle) {
                    Text("Notification").tag(AlertStyle.notification)
                    Text("Alarm").tag(AlertStyle.alarm)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // No pop-over tip here: while one is up, iOS spends the next tap anywhere on putting it away, so a
                // tap on Save or on a date chip would do nothing. The note under the section says the same.
            }
            NavigationLink {
                SoundPickerView(selection: $draft.soundID)
            } label: {
                LabeledContent("Sound", value: SoundCatalog.shared.name(id: draft.soundID))
            }
        } footer: {
            if draft.timing != .time {
                EmptyView()
            } else if !AlarmSupport.isAvailable {
                // Only one brought over from a newer iOS can be an alarm here.
                if draft.alertStyle == .alarm {
                    Text("Alarms need iOS 26.1 or later, so this will arrive as a notification.")
                }
            } else if draft.alertStyle == .notification {
                Text("Choose Alarm to ring through Silent mode and Focus.")
            } else if coordinator.alarmAccess == .denied {
                Text("Alarms are turned off for Evoke in Settings, so this will arrive as a notification.")
            }
        }
    }

    private var moreOptionsSection: some View {
        Section {
            DisclosureGroup("More Options", isExpanded: $showsMoreOptions) {
                Picker("Category", selection: $draft.categoryID) {
                    Text("None").tag(UUID?.none)
                    ForEach(categoryItems.map(\.spec)) { category in
                        Text(category.name).tag(UUID?.some(category.id))
                    }
                }
                if draft.timing == .time {
                    NavigationLink {
                        PreAlarmsView(minutes: $draft.preAlarmMinutes, kept: openingPreAlarms)
                    } label: {
                        LabeledContent("Pre-Alarms", value: draft.preAlarmMinutes.isEmpty ? "None" : "\(draft.preAlarmMinutes.count)")
                    }
                    NavigationLink {
                        NagEditorView(nag: $draft.nag, asAlarm: draft.alertStyle == .alarm && coordinator.alarmAccess.canRing)
                    } label: {
                        LabeledContent("Nag Me", value: draft.nag.map { RuleDescriber.duration(minutes: $0.intervalMinutes) } ?? "Off")
                    }
                    NavigationLink {
                        DayMinderEditorView(dayMinder: $draft.dayMinder, start: start)
                    } label: {
                        LabeledContent("DayMinder", value: draft.dayMinder.map { "\($0.slotOffsets.count) alerts" } ?? "Off")
                    }
                }
                Picker("Snooze For", selection: $draft.snoozeMinutes) {
                    ForEach(SnoozeChoice.quickMinutes, id: \.self) { minutes in
                        Text(RuleDescriber.duration(minutes: minutes)).tag(minutes)
                    }
                }
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete Reminder", role: .destructive) {
                confirmsDelete = true
            }
            .confirmationDialog("Delete this reminder?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.delete(id: spec.id)
                    dismiss()
                }
            } message: {
                if isRepeating {
                    Text("Every repeat goes, including the ones in Done.")
                }
            }
        }
    }

    /// Later is always allowed. Earlier only while it stays ahead of now, so the buttons never put it in the past.
    private static func canShift(_ date: Date, by shift: ReminderActions.Shift, calendar: Calendar) -> Bool {
        switch shift {
        case .hourLater, .dayLater: true
        case .hourEarlier, .dayEarlier: ReminderActions.applying(shift, to: date, calendar: calendar) > .now
        }
    }

    private var start: LocalDateTime {
        LocalDateTime(draft.when, calendar: store.calendar)
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (draft.timing != .place || draft.place != nil)
    }

    private func save() {
        if isNew {
            store.save(draft.applied(to: spec, calendar: store.calendar))
        } else if let current = store.reminder(id: spec.id) {
            // It may have been marked done, or had items ticked, from an alert while this was open. Saving the
            // copy the editor started with would undo that.
            store.save(draft.applied(to: current, openedAs: spec, calendar: store.calendar))
        }
        // Otherwise it was deleted meanwhile, and saving would bring it back.
        dismiss()
    }
}

/// Plain notes, or a list of tick boxes once they've been made into a checklist.
private struct NotesEditor: View {
    @Binding var notes: String
    /// Kept in the draft, so Save adds it even if Return was never pressed.
    @Binding var newItem: String

    @FocusState private var isTypingNotes: Bool
    /// Make Checklist was tapped while typing, and waits for the field to let go.
    @State private var makesChecklistWhenDone = false

    var body: some View {
        if NotesChecklist.isChecklist(notes) {
            checklist
        } else {
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(1...8)
                .focused($isTypingNotes)
                .accessibilityLabel("Notes")
                .onChange(of: isTypingNotes) { _, isTyping in
                    guard !isTyping, makesChecklistWhenDone else { return }
                    makesChecklistWhenDone = false
                    notes = NotesChecklist.makeChecklist(notes)
                }
            if !notes.isEmpty {
                Button("Make Checklist", systemImage: "checklist", action: makeChecklist)
            }
        }
    }

    /// A field still being typed in can put back its own text as it closes, over the checklist made under it, which
    /// left plain notes on iPad. So the field is let go first, and the checklist made once it has.
    private func makeChecklist() {
        guard isTypingNotes else {
            notes = NotesChecklist.makeChecklist(notes)
            return
        }
        makesChecklistWhenDone = true
        isTypingNotes = false
    }

    @ViewBuilder private var checklist: some View {
        let items = NotesChecklist.items(notes)
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            HStack {
                Button {
                    notes = NotesChecklist.toggleItem(at: index, in: notes)
                } label: {
                    Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.isChecked ? Theme.Palette.accent : .secondary)
                }
                .buttonStyle(.borderless)
                // Named for its item, or VoiceOver reads the same words on every row.
                .accessibilityLabel(item.text.isEmpty ? "Item" : item.text)
                .accessibilityValue(item.isChecked ? "Checked" : "Not checked")
                .accessibilityAddTraits(item.isChecked ? .isSelected : [])
                TextField("Item", text: binding(forItemAt: index))
            }
        }
        .onDelete { offsets in
            var remaining = items
            remaining.remove(atOffsets: offsets)
            notes = NotesChecklist.notes(from: remaining)
        }
        TextField("Add Item", text: $newItem)
            .onSubmit {
                let text = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                notes = NotesChecklist.notes(from: items + [ChecklistItem(text: text, isChecked: false)])
                newItem = ""
            }
        Button("Make Plain Notes", systemImage: "text.alignleft") {
            notes = NotesChecklist.makePlain(notes)
        }
    }

    private func binding(forItemAt index: Int) -> Binding<String> {
        Binding {
            let items = NotesChecklist.items(notes)
            return items.indices.contains(index) ? items[index].text : ""
        } set: { text in
            var items = NotesChecklist.items(notes)
            guard items.indices.contains(index) else { return }
            items[index].text = text
            notes = NotesChecklist.notes(from: items)
        }
    }
}

struct PreAlarmsView: View {
    private static let options = [5, 10, 15, 30, 60, 120, 360, 1_440, 2_880, 10_080]

    @Binding var minutes: [Int]
    /// Other lengths the reminder came with, like one imported from Apple's Reminders. They stay listed once
    /// turned off, so they can be turned back on.
    var kept: [Int] = []

    var body: some View {
        List(Self.choices(minutes: minutes, kept: kept), id: \.self) { option in
            SelectionRow("\(RuleDescriber.duration(minutes: option)) before", isSelected: minutes.contains(option)) {
                if let index = minutes.firstIndex(of: option) {
                    minutes.remove(at: index)
                } else {
                    minutes.append(option)
                }
            }
        }
        .navigationTitle("Pre-Alarms")
    }

    /// The usual lengths, plus any other the reminder has or came with, shortest first.
    static func choices(minutes: [Int], kept: [Int]) -> [Int] {
        Array(Set(options + kept + minutes)).sorted()
    }
}

struct NagEditorView: View {
    private static let intervals = [1, 2, 5, 10, 15, 30, 60]
    private static let durations = [15, 30, 60, 120, 240, 480, 1_440]

    @Binding var nag: Nag?
    let asAlarm: Bool

    var body: some View {
        Form {
            Section {
                Toggle("Nag Me", isOn: Binding {
                    nag != nil
                } set: { isOn in
                    nag = isOn ? Nag(intervalMinutes: 5, maxDurationMinutes: 60) : nil
                })
                if let nag {
                    Picker("Every", selection: Binding {
                        nag.intervalMinutes
                    } set: {
                        self.nag = Nag(intervalMinutes: $0, maxDurationMinutes: nag.maxDurationMinutes)
                    }) {
                        ForEach(Self.intervals, id: \.self) { Text(RuleDescriber.duration(minutes: $0)).tag($0) }
                    }
                    Picker("For Up To", selection: Binding {
                        nag.maxDurationMinutes
                    } set: {
                        self.nag = Nag(intervalMinutes: nag.intervalMinutes, maxDurationMinutes: $0)
                    }) {
                        ForEach(Self.durations, id: \.self) { Text(RuleDescriber.duration(minutes: $0)).tag($0) }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Keeps alerting until you mark the reminder done or the time runs out. A DayMinder takes the place of this.")
                    if let nag, let limit = RuleDescriber.limit(of: nag, asAlarm: asAlarm) {
                        Text(limit)
                    }
                }
            }
        }
        .navigationTitle("Nag Me")
    }
}

struct DayMinderEditorView: View {
    private static let intervals = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180]

    @Binding var dayMinder: DayMinder?
    let start: LocalDateTime

    var body: some View {
        Form {
            Section {
                Toggle("DayMinder", isOn: Binding {
                    dayMinder != nil
                } set: { isOn in
                    dayMinder = isOn ? DayMinder(everyMinutes: 45, durationMinutes: 480) : nil
                })
                if let dayMinder {
                    Picker("Every", selection: Binding {
                        dayMinder.everyMinutes
                    } set: {
                        self.dayMinder = DayMinder(everyMinutes: $0, durationMinutes: dayMinder.durationMinutes)
                    }) {
                        ForEach(Self.intervals, id: \.self) { Text(RuleDescriber.duration(minutes: $0)).tag($0) }
                    }
                    Picker("For", selection: Binding {
                        dayMinder.durationMinutes
                    } set: {
                        self.dayMinder = DayMinder(everyMinutes: dayMinder.everyMinutes, durationMinutes: $0)
                    }) {
                        ForEach(1...16, id: \.self) { Text(RuleDescriber.duration(minutes: $0 * 60)).tag($0 * 60) }
                    }
                }
            } footer: {
                if let dayMinder {
                    Text(RuleDescriber.describe(dayMinder, start: start))
                } else {
                    Text("Alerts at regular times through the day, every day the reminder occurs.")
                }
            }
        }
        .navigationTitle("DayMinder")
    }
}
