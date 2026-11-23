import SwiftUI

struct HelpView: View {
    @State private var search = ""

    private var matches: [HelpArticle] {
        guard !search.isEmpty else { return HelpArticle.all }
        return HelpArticle.all.filter { article in
            article.title.localizedStandardContains(search)
                || article.sections.contains { $0.0.localizedStandardContains(search) || $0.1.localizedStandardContains(search) }
        }
    }

    var body: some View {
        List(matches) { article in
            NavigationLink {
                HelpArticleView(article: article)
            } label: {
                Label(article.title, systemImage: article.symbolName)
            }
        }
        .overlay {
            if matches.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle("Help")
        .searchable(text: $search, prompt: "Search help")
    }
}

private struct HelpArticleView: View {
    let article: HelpArticle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(article.sections, id: \.0) { heading, body in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(heading)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(LocalizedStringKey(body))
                    }
                }
            }
            .padding()
            .frame(maxWidth: 640, alignment: .leading)
        }
        .navigationTitle(article.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HelpArticle: Identifiable {
    let title: String
    let symbolName: String
    /// Heading and text. The text can use Markdown for emphasis.
    let sections: [(String, String)]

    var id: String { title }

    static let all = [
        HelpArticle(title: "Adding Reminders", symbolName: "bell.badge", sections: [
            ("The quick way", "Tap **Quick reminder**, type a title, and tap a time. That's all it takes."),
            ("With more detail", "Tap **+** to choose a date, how it repeats, its sound and whether it's a notification or an alarm. Everything else is under **More Options**."),
            ("Notes and checklists", "Add notes under the title. Tap **Make Checklist** to turn each line into an item you can tick. A checklist also appears in the reminder's notification, where you can tick items without opening the app."),
            ("Repeats", "Choose a common repeat, or use **Custom** for anything from every few minutes to every few years, on chosen weekdays, or on a day like the second Tuesday of the month. A repeat can stop after a number of times or on a date."),
            ("Changing a repeating reminder", "Tap it to move just this time, or to mark it **Done**. To change the reminder itself, tap **Edit Repeating Reminder**: a new time, repeat or alert applies to every repeat from the one shown, and the ones already done stay in Done. Marking a repeat done unticks its checklist, ready for the next one."),
        ]),
        HelpArticle(title: "When a Reminder Goes Off", symbolName: "alarm", sections: [
            ("Notification or alarm", "A notification respects Silent mode and Focus. An **alarm** rings through both and fills the Lock Screen, so choose it for anything you can't miss."),
            ("Done and Snooze", "Touch and hold a notification for **Done** and the snooze times. Tap it instead, or tap a reminder in the list, to mark it **Done**, or to pick a new time or step it an hour or a day either way and tap **Save**. For a repeating reminder, that changes only this time. A reminder that goes off at a place has just **Done**, since there's no time to move it to. Tap one under **Done** to reopen it."),
            ("Nag Me", "Under **More Options**, Nag Me keeps alerting until you mark the reminder done or the time you set runs out. iOS only holds so many alerts at once, so a long one may ask you to open the app to line up the rest. The Nag Me screen tells you when."),
            ("DayMinders", "A DayMinder alerts at regular times through the day, such as every 45 minutes for 8 hours, on each day the reminder occurs."),
            ("Pre-alarms", "Pre-alarms give you notice before a reminder, from 5 minutes to a week ahead."),
            ("Reminders a long way off", "iOS holds a limited number of alerts per app, so Evoke keeps the soonest ones scheduled and tops them up when it runs. If you ever see **Open Evoke**, opening the app schedules the rest."),
        ]),
        HelpArticle(title: "Places", symbolName: "mappin.and.ellipse", sections: [
            ("Location reminders", "In a reminder, choose **Place**, search for somewhere, and say whether to alert on arriving, leaving or both. Set how close counts with the distance slider."),
            ("Good to know", "Places arrive as notifications, and iOS watches about 20 at a time, so only the first 20 are active. Evoke needs location access for this."),
        ]),
        HelpArticle(title: "Timers", symbolName: "timer", sections: [
            ("Tap, spin and go", "Spin the wheels and tap **Start**, or tap one of the buttons below them. These quick timers go away when they stop. Tap the pencil after them to change those buttons, delete them or add your own, up to 7."),
            ("Saved timers", "Tap **+** to save a timer you use often. It can count down, count up, or run a **queue** of steps one after another, with an alert at the end of each."),
            ("Super size", "Tap a running timer for digits big enough to read across a room. The screen stays on, and it works sideways too. Tap anywhere to pause."),
            ("On the Lock Screen", "Running timers appear on the Lock Screen and in the Dynamic Island, with buttons to pause and stop them. When one runs out, it says how long it ran."),
        ]),
        HelpArticle(title: "Staying Organized", symbolName: "tag", sections: [
            ("Categories", "Make categories in Settings, each with a color and symbol, then use the filter button to see one at a time."),
            ("Searching", "Pull down in the reminders list to search titles and notes."),
            ("Up Next widget", "Add the Up Next widget to your Home Screen or Lock Screen to see what's coming."),
        ]),
        HelpArticle(title: "Siri and Shortcuts", symbolName: "waveform", sections: [
            ("Asking Siri", "Try *Add a reminder in Evoke*, *Start a timer in Evoke*, or *Snooze a reminder in Evoke*."),
            ("Shortcuts", "The same actions are in the Shortcuts app, ready to use in your own automations."),
        ]),
        HelpArticle(title: "Backups and Sharing", symbolName: "externaldrive", sections: [
            ("Backups", "Evoke backs up once a day and keeps the last 7. In **Settings > Backups** you can back up now, send a backup by Mail or AirDrop, or save one to Files."),
            ("Restoring", "Restoring replaces everything with what's in the backup. Your current data is backed up first, so you can go back."),
            ("From Apple's Reminders", "**Settings > Import from Reminders** copies reminders across, including their dates and repeats. Your reminders in Apple's app aren't changed."),
        ]),
    ]
}
