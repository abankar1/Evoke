import ReminderCore
import SwiftData
import SwiftUI
import TipKit

struct RemindersView: View {
    /// What the editor sheet is open for.
    private struct EditorRequest: Identifiable {
        let spec: ReminderSpec
        let isNew: Bool
        var id: UUID { spec.id }
    }

    @Environment(ReminderStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AlertCoordinator.self) private var coordinator
    @Environment(\.openURL) private var openURL
    @Query private var items: [ReminderItem]
    @Query private var records: [OccurrenceRecord]
    @Query(sort: \CategoryItem.sortOrder) private var categoryItems: [CategoryItem]

    @State private var search = ""
    @State private var editor: EditorRequest?
    /// A due reminder tapped in the list, shown with its quick ways to put it off.
    @State private var quickCard: AlertReference?
    /// Edit chosen on the quick card, opened once the card has gone.
    @State private var editAfterCard: ReminderSpec?
    @State private var isQuickAdding = false

    private let quickAddTip = QuickAddTip()
    private let swipeTip = SwipeToFinishTip()

    var body: some View {
        NavigationStack {
            // Reminders fall due on the minute, so that's how often sections can change.
            TimelineView(.everyMinute) { context in
                content(now: context.date)
            }
            .navigationTitle("Reminders")
            .glassBars()
            .searchable(text: $search, prompt: "Search reminders")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { filterMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Reminder", systemImage: "plus") {
                        editor = EditorRequest(spec: settings.newReminder(), isNew: true)
                    }
                }
            }
            .sheet(item: $editor) { request in
                ReminderEditorView(spec: request.spec, isNew: request.isNew)
            }
            .sheet(item: $quickCard, onDismiss: openEditAfterCard) { reference in
                AlertPopupView(reference: reference) {
                    editAfterCard = store.reminder(id: reference.reminderID)
                    quickCard = nil
                }
            }
        }
    }

    private var categories: [CategorySpec] { categoryItems.map(\.spec) }

    private func content(now: Date) -> some View {
        let calendar = store.calendar
        let groups = ReminderList.groups(
            reminders: items.map(\.spec), states: records.map(\.state), categoryID: categoryFilter, search: search,
            show: settings.reminderListShow,
            now: now, calendar: calendar)
        return List {
            if coordinator.notificationAccess == .denied {
                notificationsOffSection
            }
            if !groups.isEmpty, !isQuickAdding {
                TipView(swipeTip)
                    .glassTip()
                    .listRowBackground(Color.clear)
            }
            ForEach(groups) { group in
                Section(group.section.title) {
                    ForEach(group.rows, id: \.key) { row in
                        rowView(row, now: now)
                    }
                }
            }
        }
        .overlay {
            // At large text sizes the keyboard and time chips would land on top of it.
            if groups.isEmpty, !isQuickAdding { emptyState }
        }
        .safeAreaBar(edge: .bottom) {
            // A bar lays its children on top of each other, so these need a stack to sit one above the other.
            VStack(spacing: 8) {
                if !isQuickAdding {
                    TipView(quickAddTip)
                        .glassTip()
                        .padding(.horizontal)
                }
                QuickAddBar(
                    isActive: $isQuickAdding,
                    times: QuickTimes.options(
                        now: now, calendar: calendar, morningHour: settings.morningHour, eveningHour: settings.eveningHour),
                    onAdd: { title, start in
                        // In the category being shown, or the filter would hide it the moment it's added.
                        var spec = settings.newReminder(title: title.isEmpty ? "Reminder" : title, start: start)
                        spec.categoryID = categoryFilter
                        store.save(spec)
                    },
                    onPick: { title in
                        var spec = settings.newReminder(title: title)
                        spec.categoryID = categoryFilter
                        editor = EditorRequest(spec: spec, isNew: true)
                    })
            }
            // The tip and the field float on their own glass. With the keyboard up the list would show through the time
            // buttons, so there's a solid backing then.
            .background {
                if isQuickAdding {
                    Color(.systemGroupedBackground)
                        .ignoresSafeArea()
                }
            }
        }
        .onChange(of: isQuickAdding) { _, isTyping in
            // Using the field is what the tip asks for, so it has done its job.
            if isTyping { quickAddTip.invalidate(reason: .actionPerformed) }
        }
    }

    private var notificationsOffSection: some View {
        Section {
            Label("Notifications are off, so reminders can't alert you.", systemImage: "bell.slash")
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if categoryFilter != nil {
            ContentUnavailableView("Nothing in This Category", systemImage: "tag")
        } else if settings.reminderListShow == .done {
            ContentUnavailableView(
                "Nothing Done Yet", systemImage: "checkmark.circle",
                description: Text("Reminders you mark done are kept here, and can be reopened."))
        } else {
            ContentUnavailableView(
                "No Reminders Yet", systemImage: "bell",
                description: Text("Type one below, or tap + for more options."))
        }
    }

    /// The saved category, unless it has since been deleted.
    private var categoryFilter: UUID? {
        settings.reminderCategoryFilter.flatMap { id in categories.contains { $0.id == id } ? id : nil }
    }

    private var isFiltered: Bool { settings.reminderListShow != .all || categoryFilter != nil }

    private static func name(of show: ReminderList.Show) -> String {
        switch show {
        case .all: "All"
        case .upcoming: "Upcoming"
        case .done: "Done"
        }
    }

    /// What the list is showing, on the button itself, so it's clear at a glance.
    private var filterName: String {
        let category = categories.first { $0.id == categoryFilter }?.name
        return [Self.name(of: settings.reminderListShow), category].compactMap(\.self).joined(separator: " · ")
    }

    /// What's chosen here stays until it's changed or reset, across launches too.
    private var filterMenu: some View {
        @Bindable var settings = settings
        return Menu {
            Section("Show") {
                Picker("Show", selection: $settings.reminderListShow) {
                    Label("All", systemImage: "tray.full").tag(ReminderList.Show.all)
                    Label("Upcoming", systemImage: "calendar").tag(ReminderList.Show.upcoming)
                    Label("Done", systemImage: "checkmark.circle").tag(ReminderList.Show.done)
                }
            }
            if !categories.isEmpty {
                Section("Category") {
                    Picker("Category", selection: $settings.reminderCategoryFilter) {
                        Label("All Categories", systemImage: "square.grid.2x2").tag(UUID?.none)
                        ForEach(categories) { category in
                            Label(category.name, systemImage: category.symbolName).tag(UUID?.some(category.id))
                        }
                    }
                }
            }
            if isFiltered {
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    settings.reminderListShow = .all
                    settings.reminderCategoryFilter = nil
                }
            }
        } label: {
            // A toolbar shows a label's icon alone, so these are laid out by hand to keep the words.
            HStack(spacing: 6) {
                Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                Text(filterName)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
        }
        .tint(.accentColor)
        .accessibilityLabel("Filter, showing \(filterName)")
    }

    private func rowView(_ row: ReminderList.Row, now: Date) -> some View {
        let isDone = row.status.section == .done
        return ReminderRowView(
            row: row, category: categories.first { $0.id == row.reminder.categoryID }, now: now,
            onToggle: { toggle(row) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            // An open reminder gets the short pop-up, with the quick ways to move it and a way into the editor.
            // A place reminder has no time to move, so it only gets one once it's due.
            let isTimed = if case .time = row.reminder.trigger { true } else { false }
            if !isDone, row.status.section == .due || isTimed {
                quickCard = AlertReference(reminderID: row.id, occurrence: nil)
            } else {
                editor = EditorRequest(spec: row.reminder, isNew: false)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(isDone ? "Reopen" : "Done", systemImage: isDone ? "arrow.uturn.backward" : "checkmark") {
                toggle(row)
            }
            .tint(isDone ? .blue : .green)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // A finished occurrence is part of a reminder that carries on, so deleting from it would take the lot.
            if row.doneOccurrence == nil {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    store.delete(id: row.id)
                }
            }
            // Only the ways it can go: a daily reminder has no room for a day later, for one.
            if canShift(row, by: .dayLater) {
                Button("+1 Day") { shift(row, by: .dayLater) }
                    .tint(.indigo)
                    .accessibilityLabel("1 day later")
            }
            if canShift(row, by: .hourLater) {
                Button("+1 Hour") { shift(row, by: .hourLater) }
                    .tint(.orange)
                    .accessibilityLabel("1 hour later")
            }
        }
        .contextMenu {
            Button(isDone ? "Reopen" : "Done", systemImage: isDone ? "arrow.uturn.backward" : "checkmark") {
                toggle(row)
            }
            if canShift(row, by: .hourLater) {
                Button("1 Hour Later", systemImage: "clock.arrow.circlepath") { shift(row, by: .hourLater) }
            }
            if canShift(row, by: .dayLater) {
                Button("1 Day Later", systemImage: "calendar.badge.clock") { shift(row, by: .dayLater) }
            }
            if row.status.section == .due || row.status.snoozedUntil != nil {
                Menu("Snooze", systemImage: "zzz") {
                    ForEach(SnoozeChoice.quickMinutes, id: \.self) { minutes in
                        Button(RuleDescriber.duration(minutes: minutes)) {
                            Task { await coordinator.snooze(row.id, until: .now.addingTimeInterval(TimeInterval(minutes * 60))) }
                        }
                    }
                }
            }
            ShareLink(item: shareItem(for: row.reminder), preview: SharePreview(row.reminder.title.isEmpty ? "Reminder" : row.reminder.title))
            if row.doneOccurrence == nil {
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    store.delete(id: row.id)
                }
            }
        }
    }

    private func shareItem(for reminder: ReminderSpec) -> ReminderShareItem {
        ReminderShareItem(spec: reminder, categoryName: categories.first { $0.id == reminder.categoryID }?.name)
    }

    private func canShift(_ row: ReminderList.Row, by shift: ReminderActions.Shift) -> Bool {
        row.status.section != .done && coordinator.canShift(row.id, by: shift)
    }

    private func shift(_ row: ReminderList.Row, by shift: ReminderActions.Shift) {
        Task { await coordinator.shift(row.id, by: shift) }
    }

    private func openEditAfterCard() {
        guard let spec = editAfterCard else { return }
        editAfterCard = nil
        editor = EditorRequest(spec: spec, isNew: false)
    }

    private func toggle(_ row: ReminderList.Row) {
        if let occurrence = row.doneOccurrence {
            Haptics.reopened()
            store.reopen(id: row.id, occurrence: occurrence)
        } else if row.status.section == .done {
            Haptics.reopened()
            store.reopen(id: row.id)
        } else {
            Haptics.done()
            Task { await coordinator.markDone(row.id) }
        }
    }
}

private struct ReminderRowView: View {
    let row: ReminderList.Row
    let category: CategorySpec?
    let now: Date
    let onToggle: () -> Void

    var body: some View {
        let isDone = row.status.section == .done
        let progress = NotesChecklist.progress(row.reminder.notes)
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(category?.color ?? .accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDone ? "Reopen" : "Done")

            VStack(alignment: .leading, spacing: 2) {
                Text(row.reminder.title.isEmpty ? "Reminder" : row.reminder.title)
                    .foregroundStyle(isDone ? .secondary : .primary)
                let subtitle = ReminderFormat.subtitle(for: row, now: now)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(row.status.section == .due ? .red : .secondary)
                }
            }

            Spacer(minLength: 0)

            if progress.total > 0 {
                Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("\(progress.done) of \(progress.total) items done")
            }
            // Only a time can ring as an alarm. Places come as notifications, and No Alert doesn't alert at all.
            if row.reminder.alertStyle == .alarm, case .time = row.reminder.trigger {
                Image(systemName: "alarm.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Alarm")
            }
            if let category {
                Image(systemName: category.symbolName)
                    .font(.footnote)
                    .foregroundStyle(category.color)
                    .accessibilityLabel(category.name)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: isDone ? "Reopen" : "Done", onToggle)
    }
}

/// Add a reminder in a couple of taps: type, then pick a time.
private struct QuickAddBar: View {
    @Binding var isActive: Bool
    let times: [QuickTime]
    let onAdd: (String, LocalDateTime) -> Void
    let onPick: (String) -> Void

    @State private var title = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            if isFocused {
                ChipFlow(spacing: 8) {
                    ForEach(times) { time in
                        Button(time.label) { add(at: time) }
                    }
                    Button("Pick…") {
                        let text = title
                        finish()
                        onPick(text)
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(.horizontal)
            }
            TextField("Quick reminder", text: $title)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { addWithDefaultTime() }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .floatingGlass(in: .capsule, interactive: true)
                .padding(.horizontal)
        }
        .padding(.top, isFocused ? 12 : 0)
        .padding(.bottom, 8)
        .onChange(of: isFocused) { _, focused in isActive = focused }
    }

    private func add(at time: QuickTime) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        finish()
        onAdd(text, time.start)
    }

    /// Return with nothing typed just closes the keyboard.
    private func addWithDefaultTime() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, times.count > 1 else {
            finish()
            return
        }
        add(at: times[1])
    }

    private func finish() {
        title = ""
        isFocused = false
    }
}

/// Chips in rows, wrapping when the next one won't fit. A horizontal scroll view is the obvious home for these, but
/// it drops quick taps for up to a second after typing, which is exactly when they get tapped.
struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = Self.frames(for: subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing)
        return CGSize(
            width: proposal.width ?? frames.map(\.maxX).max() ?? 0,
            height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (subview, frame) in zip(subviews, Self.frames(for: sizes, width: bounds.width, spacing: spacing)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    static func frames(for sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        for size in sizes {
            if origin.x > 0 && origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: CGSize(width: min(size.width, width), height: size.height)))
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}
