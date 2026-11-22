import Foundation
import Observation
import SwiftUI
import ReminderCore

/// The Reminders list, worked out on a background thread. The screen only draws the result, so opening the quick
/// reminder toolbar, scrolling and animations never wait while every reminder is decoded and put in its place.
@MainActor @Observable
final class ReminderListModel {
    /// What the list is worked out from. Any change to it means a new list.
    struct Query: Equatable, Sendable {
        /// The store's revision, so any change to the reminders brings a new list.
        var revision: Int
        var now: Date
        var show: ReminderList.Show
        var categoryID: UUID?
        var search: String
    }

    /// Everything the list shows, ready to draw.
    struct Content: Sendable {
        var groups: [ReminderList.Group] = []
        var categories: [CategorySpec] = []
        /// The ways each reminder still to deal with can be moved, for its swipe and menu buttons. Worked out once
        /// here rather than looked up again for every row each time the screen redraws.
        var shifts: [UUID: Set<ReminderActions.Shift>] = [:]

        func category(id: UUID?) -> CategorySpec? {
            guard let id else { return nil }
            return categories.first { $0.id == id }
        }
    }

    /// The moves the list offers, so they're the only ones worked out.
    nonisolated static let offeredShifts: [ReminderActions.Shift] = [.hourLater, .dayLater]

    private(set) var content = Content()
    /// Until the first list arrives, an empty one doesn't mean there's nothing to show.
    private(set) var isLoaded = false
    /// The store revision the list on screen reflects.
    @ObservationIgnored private(set) var shownRevision = -1
    /// Set for a change the user made with a tap, such as marking one done, so the rows around it slide into their new
    /// places rather than jump. `alongside` runs in the same animation, for the row's own part in it.
    @ObservationIgnored private var nextChange: (animation: Animation, alongside: () -> Void)?

    func animateNextChange(_ animation: Animation, alongside: @escaping () -> Void = {}) {
        nextChange = (animation, alongside)
    }

    /// The latest unsearched list, so a new screen starts with it rather than empty. An empty first frame would
    /// show for a moment, and leaves the search field pulled down as if the list had been scrolled.
    private static var latest: (content: Content, revision: Int)?

    init() {
        if let latest = Self.latest {
            content = latest.content
            isLoaded = true
            shownRevision = latest.revision
        }
    }

    /// Works out the first list at launch, before any screen asks for it.
    static func prime(from store: ReminderStore, settings: AppSettings) {
        let query = Query(
            revision: store.revision, now: .now, show: settings.reminderListShow,
            categoryID: settings.reminderCategoryFilter, search: "")
        latest = (content(from: store.rawSnapshot(), query: query, calendar: store.calendar), query.revision)
    }

    /// Works the list out for `query`. Only the stored bytes are read on the main thread; decoding and sorting happen
    /// on another. A newer query cancels this one, and a cancelled one leaves the list as it was.
    func load(_ query: Query, from store: ReminderStore) async {
        let raw = store.rawSnapshot()
        let calendar = store.calendar
        let content = await Task.detached(priority: .userInitiated) {
            Self.content(from: raw, query: query, calendar: calendar)
        }.value
        guard !Task.isCancelled else { return }
        let apply = {
            self.content = content
            self.isLoaded = true
            self.shownRevision = query.revision
        }
        if let change = nextChange, query.revision > shownRevision {
            nextChange = nil
            withAnimation(change.animation) {
                apply()
                change.alongside()
            }
        } else {
            apply()
        }
        if query.search.isEmpty { Self.latest = (content, query.revision) }
    }

    /// For an animation that should carry on once a change is on screen. Gives up after about a second, so one that
    /// never arrives, because the screen has gone, doesn't hold it forever.
    func waitUntilShown(revision: Int) async {
        for _ in 0..<60 where shownRevision < revision {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    nonisolated static func content(from raw: ReminderStore.RawSnapshot, query: Query, calendar: Calendar) -> Content {
        let (reminders, states, categories) = raw.decoded()
        // A category that has since been deleted filters nothing out.
        let categoryID = query.categoryID.flatMap { id in categories.contains { $0.id == id } ? id : nil }
        let groups = ReminderList.groups(
            reminders: reminders, states: states, categoryID: categoryID, search: query.search, show: query.show,
            now: query.now, calendar: calendar)
        let statesByReminder = Dictionary(grouping: states, by: \.reminderID)
        var shifts: [UUID: Set<ReminderActions.Shift>] = [:]
        for row in groups.flatMap(\.rows) where row.status.section != .done && row.doneOccurrence == nil {
            let own = statesByReminder[row.id] ?? []
            shifts[row.id] = Set(offeredShifts.filter {
                ReminderActions.shifted(row.reminder, states: own, by: $0, now: query.now, calendar: calendar) != nil
            })
        }
        return Content(groups: groups, categories: categories, shifts: shifts)
    }
}
