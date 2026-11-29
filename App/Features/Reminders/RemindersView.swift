import EvokeCore
import SwiftUI
import TipKit

struct RemindersView: View {
    /// What the editor sheet is open for.
    private struct EditorRequest: Identifiable {
        let spec: ReminderSpec
        let isNew: Bool
        /// For a saved reminder with a time: where the editor starts from, such as the repeat it's on.
        var editStart: ReminderActions.EditStart?
        var id: UUID { spec.id }
    }

    /// A row under Done that was tapped, shown with a way to reopen it.
    private struct DoneCardRequest: Identifiable {
        let row: ReminderList.Row
        var id: String { row.key }
    }

    @Environment(ReminderStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AlertCoordinator.self) private var coordinator
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The list itself, worked out on a background thread.
    @State private var list = ReminderListModel()
    /// The quick reminder toolbar's state, kept apart so the toolbar never redraws the list.
    @State private var quickAdd = QuickAddModel()
    @State private var search = ""
    @State private var editor: EditorRequest?
    /// A due reminder tapped in the list, shown with its quick ways to put it off.
    @State private var quickCard: AlertReference?
    /// A finished reminder tapped in the list, shown with a way to reopen it.
    @State private var doneCard: DoneCardRequest?
    /// Edit chosen on a card, opened once the card has gone.
    @State private var editAfterCard: ReminderSpec?
    /// Rows just marked done, which fall away before the list moves them.
    @State private var falling: Set<String> = []
    /// Rows just marked done, being ticked, struck through and taken off the list before it moves them.
    @State private var striking: [String: StrikePhase] = [:]
    /// Rows on their way out of the list, from the tap until they land, so they can't be finished twice.
    @State private var finishing: Set<String> = []
    /// Rows just reopened, which start fallen and rise back into place.
    @State private var rising: Set<String> = []
    /// Finished rows just tapped to reopen, which lift away before the list moves them.
    @State private var lifting: Set<String> = []

    private let quickAddTip = QuickAddTip()
    private let swipeTip = SwipeToFinishTip()

    var body: some View {
        NavigationStack {
            // Reminders fall due on the minute, so that's how often sections can change.
            TimelineView(.everyMinute) { context in
                content(now: context.date)
                    // Worked out again whenever the reminders, the filter, the search or the minute changes.
                    .task(id: query(now: context.date)) { await list.load(query(now: context.date), from: store) }
            }
            .navigationTitle("Reminders")
            .glassBars()
            .searchable(text: $search, prompt: "Search reminders")
            .modifier(QuickAddScrollLock(model: quickAdd))
            .bottomBar {
                QuickAddArea(model: quickAdd, tip: quickAddTip, onAdd: addQuickReminder, onPick: pickTime)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { filterMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Reminder", systemImage: "plus") {
                        editor = EditorRequest(spec: settings.newReminder(), isNew: true)
                    }
                }
            }
            .sheet(item: $editor) { request in
                ReminderEditorView(spec: request.spec, isNew: request.isNew, editStart: request.editStart)
            }
            .sheet(item: $quickCard, onDismiss: openEditAfterCard) { reference in
                AlertPopupView(reference: reference) {
                    editAfterCard = store.reminder(id: reference.reminderID)
                    quickCard = nil
                } onMarkDone: {
                    // The list row shows it's done once the pop-up has slid down out of the way.
                    let id = reference.reminderID
                    finishThenMarkDone(id: id, key: id.uuidString, delay: .milliseconds(350))
                }
            }
            .sheet(item: $doneCard, onDismiss: openEditAfterCard) { request in
                DoneReminderCard(row: request.row) {
                    // The row lifts out of Done once the card has slid down out of the way.
                    let row = request.row
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        reopen(row)
                    }
                } onEdit: {
                    editAfterCard = store.reminder(id: request.row.id)
                    doneCard = nil
                }
            }
        }
        .overlay { QuickAddPutAway(model: quickAdd) }
    }

    private var categories: [CategorySpec] { list.content.categories }

    private func query(now: Date) -> ReminderListModel.Query {
        ReminderListModel.Query(
            revision: store.revision, now: now, show: settings.reminderListShow,
            categoryID: settings.reminderCategoryFilter, search: search)
    }

    private func content(now: Date) -> some View {
        let groups = list.content.groups
        return List {
            if coordinator.notificationAccess == .denied {
                notificationsOffSection
            }
            if !groups.isEmpty {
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
            if list.isLoaded, groups.isEmpty {
                EmptyListOverlay(quickAdd: quickAdd) { emptyState }
            }
        }
    }

    /// A reminder from the quick reminder toolbar. It goes in the category being shown, or the filter would hide it
    /// the moment it's added.
    private func addQuickReminder(title: String, start: LocalDateTime) {
        var spec = settings.newReminder(title: title.isEmpty ? "Reminder" : title, start: start)
        spec.categoryID = categoryFilter
        store.save(spec)
    }

    /// Pick… on the toolbar: the editor, with what's been typed so far.
    private func pickTime(title: String) {
        var spec = settings.newReminder(title: title)
        spec.categoryID = categoryFilter
        editor = EditorRequest(spec: spec, isNew: true)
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
                description: Text(settings.showsQuickReminder ? "Type one below, or tap + for more options." : "Tap + to add one."))
        }
    }

    /// The saved category, unless it has since been deleted. Taken at its word until the categories have loaded.
    private var categoryFilter: UUID? {
        settings.reminderCategoryFilter.flatMap { id in !list.isLoaded || categories.contains { $0.id == id } ? id : nil }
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
            .foregroundStyle(Theme.Palette.accent)
            .padding(.horizontal, 6)
        }
        .tint(Theme.Palette.accent)
        .accessibilityLabel("Filter, showing \(filterName)")
    }

    private func rowView(_ row: ReminderList.Row, now: Date) -> some View {
        let isDone = row.status.section == .done
        let isFalling = falling.contains(row.key) || rising.contains(row.key)
        return ReminderRowView(
            row: row, category: list.content.category(id: row.reminder.categoryID), now: now,
            style: settings.doneAnimation, strike: striking[row.key],
            isFalling: falling.contains(row.key), isLifting: lifting.contains(row.key), onToggle: { toggle(row) }
        )
        .modifier(FallAway(isFalling: isFalling))
        .modifier(StrikeAway(phase: striking[row.key]))
        .modifier(LiftAway(isLifting: lifting.contains(row.key)))
        .contentShape(Rectangle())
        .onTapGesture {
            // On its way out of the list already.
            guard !finishing.contains(row.key) else { return }
            // An open reminder gets the short pop-up, with the quick ways to move it and a way into the editor. A
            // finished one gets a card with a way to reopen it. A place reminder has no time to move, so it only gets
            // the pop-up once it's due.
            let isTimed = if case .time = row.reminder.trigger { true } else { false }
            if isDone {
                doneCard = DoneCardRequest(row: row)
            } else if row.status.section == .due || isTimed {
                quickCard = AlertReference(reminderID: row.id, occurrence: nil)
            } else {
                editor = EditorRequest(spec: row.reminder, isNew: false)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(isDone ? "Reopen" : "Done", systemImage: isDone ? "arrow.uturn.backward" : "checkmark") {
                toggle(row)
            }
            .tint(isDone ? Theme.Palette.reopen : Theme.Palette.done)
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
                    .tint(Theme.Palette.laterDay)
                    .accessibilityLabel("1 day later")
            }
            if canShift(row, by: .hourLater) {
                Button("+1 Hour") { shift(row, by: .hourLater) }
                    .tint(Theme.Palette.laterHour)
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
            if row.doneOccurrence == nil {
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    store.delete(id: row.id)
                }
            }
        }
    }

    /// Worked out with the list, so drawing a row never goes back to the store.
    private func canShift(_ row: ReminderList.Row, by shift: ReminderActions.Shift) -> Bool {
        row.status.section != .done && list.content.shifts[row.id]?.contains(shift) == true
    }

    private func shift(_ row: ReminderList.Row, by shift: ReminderActions.Shift) {
        Task { await coordinator.shift(row.id, by: shift) }
    }

    private func openEditAfterCard() {
        guard let spec = editAfterCard else { return }
        editAfterCard = nil
        // A repeating reminder opens at the repeat it's on, so its time and repeat read from there.
        editor = EditorRequest(spec: spec, isNew: false, editStart: store.editStart(id: spec.id))
    }

    /// Back out of Done. The finished row lifts up and away where it was tapped, then the reminder goes back to its
    /// place, rising into it, so it's seen leaving and, if that's on screen too, arriving.
    private func reopen(_ row: ReminderList.Row) {
        Haptics.reopened()
        let reopen = {
            if let occurrence = row.doneOccurrence {
                store.reopen(id: row.id, occurrence: occurrence)
            } else {
                store.reopen(id: row.id)
            }
        }
        guard !reduceMotion else { return reopen() }
        let doneKey = row.key
        // An open row's key is the reminder's own id.
        let openKey = row.reminder.id.uuidString
        withAnimation(.easeOut(duration: LiftAway.duration)) { _ = lifting.insert(doneKey) }
        Task {
            try? await Task.sleep(for: .seconds(LiftAway.duration))
            var still = Transaction()
            still.disablesAnimations = true
            // It comes back fallen, ready to rise into its place.
            withTransaction(still) { _ = rising.insert(openKey) }
            // The list makes room for it smoothly, and the lifted row goes in the same movement.
            list.animateNextChange(Self.listMovement) { _ = lifting.remove(doneKey) }
            reopen()
            await list.waitUntilShown(revision: store.revision)
            withTransaction(still) { _ = lifting.remove(doneKey) }
            withAnimation(.spring(duration: 0.5, bounce: 0.25)) { _ = rising.remove(openKey) }
        }
    }

    /// How the rows around a finished or reopened reminder slide into their new places.
    private static let listMovement = Animation.smooth(duration: 0.45)

    /// Marks it done once it has shown it's done, the way chosen in Settings. `delay` leaves time for a pop-up to get
    /// out of the way first.
    private func finishThenMarkDone(id: UUID, key: String, delay: Duration = .zero) {
        // Already on its way out: a second tap would mark the next repeat done too.
        guard !finishing.contains(key) else { return }
        finishing.insert(key)
        Task {
            if reduceMotion {
                await coordinator.markDone(id)
                await list.waitUntilShown(revision: store.revision)
            } else {
                if delay > .zero { try? await Task.sleep(for: delay) }
                switch settings.doneAnimation {
                case .strikeOff: await strikeThenMarkDone(id: id, key: key)
                case .fallAway: await fallThenMarkDone(id: id, key: key)
                }
            }
            finishing.remove(key)
        }
    }

    /// Ticks it, strikes it through and slides it off, then marks it done.
    private func strikeThenMarkDone(id: UUID, key: String) async {
        await StrikeOff.play { striking[key] = $0 }
        // As with falling away, the rows below slide up into the gap it leaves. It stays hidden while it moves, then
        // fades in where it lands, looking as it does there: struck through in Done, or open at its next time.
        list.animateNextChange(Self.listMovement)
        await coordinator.markDone(id)
        await list.waitUntilShown(revision: store.revision)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { striking[key] = .landing }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.easeOut(duration: 0.3)) { striking[key] = nil }
    }

    /// Marks it done after it falls away.
    private func fallThenMarkDone(id: UUID, key: String) async {
        withAnimation(.easeIn(duration: FallAway.duration)) { _ = falling.insert(key) }
        try? await Task.sleep(for: .seconds(FallAway.duration))
        // The rows below slide up into the gap it leaves. It stays hidden while it moves, then fades in where it
        // lands: in Done, or at its next time if it repeats.
        list.animateNextChange(Self.listMovement)
        await coordinator.markDone(id)
        await list.waitUntilShown(revision: store.revision)
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.easeOut(duration: 0.3)) { _ = falling.remove(key) }
    }

    private func toggle(_ row: ReminderList.Row) {
        if row.doneOccurrence != nil || row.status.section == .done {
            reopen(row)
        } else {
            guard !finishing.contains(row.key) else { return }
            Haptics.done()
            // It shows it's done first, then the list takes it to Done, or to its next time if it repeats.
            finishThenMarkDone(id: row.id, key: row.key)
        }
    }
}

private struct ReminderRowView: View {
    let row: ReminderList.Row
    let category: CategorySpec?
    let now: Date
    var style = DoneAnimation.strikeOff
    /// How far it has got in being struck off, when it's on its way out of the list.
    var strike: StrikePhase?
    var isFalling = false
    var isLifting = false
    let onToggle: () -> Void

    var body: some View {
        let isDone = (row.status.section == .done && !isLifting) || isFalling
        // Struck off, a finished reminder stays struck through under Done.
        let isTicked = strike?.isTicked ?? isDone
        let isStruck = strike?.isStruck ?? (isDone && style == .strikeOff)
        let looksDone = style == .strikeOff ? isStruck : isDone
        let progress = NotesChecklist.progress(row.reminder.notes)
        HStack(spacing: 12) {
            Button(action: onToggle) {
                DoneCircle(style: style, isTicked: isTicked)
                    .font(.title2)
                    .foregroundStyle(category?.color ?? Theme.Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDone ? "Reopen" : "Done")

            VStack(alignment: .leading, spacing: 2) {
                // The colour goes on the view, not the text: the line through it is drawn in the view's colour, and
                // a colour set on the text itself would leave the line black over grey.
                Text(row.reminder.title.isEmpty ? "Reminder" : row.reminder.title)
                    .struck(isStruck)
                    .foregroundStyle(looksDone ? .secondary : .primary)
                let subtitle = ReminderFormat.subtitle(for: row, now: now)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(row.status.section == .due ? Theme.Palette.attention : .secondary)
                }
            }

            Spacer(minLength: 0)

            // Not on one finished repeat: its ticks were cleared for the next, so the count is the next one's.
            if progress.total > 0, row.doneOccurrence == nil {
                Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("\(progress.done) of \(progress.total) items done")
            }
            // Only a time can ring as an alarm, and only from iOS 26.1. Places come as notifications, and No Alert doesn't
            // alert at all.
            if AlarmSupport.isAvailable, row.reminder.alertStyle == .alarm, case .time = row.reminder.trigger {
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

/// A finished row being reopened lifts up and fades, the other way from one falling away when it's done.
private struct LiftAway: ViewModifier {
    static let duration = 0.35
    let isLifting: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isLifting ? 1.04 : 1)
            .offset(y: isLifting ? -22 : 0)
            .opacity(isLifting ? 0 : 1)
    }
}

/// The empty list's message, out of the way while a quick reminder is typed: at large text sizes the keyboard and the
/// toolbar's times would land on top of it.
private struct EmptyListOverlay<Message: View>: View {
    let quickAdd: QuickAddModel
    @ViewBuilder let message: Message

    var body: some View {
        if !quickAdd.isActive { message }
    }
}
