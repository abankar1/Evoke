#if DEBUG
import ReminderCore
import SwiftUI
import UserNotifications

/// What the planner wants and what iOS actually holds.
struct ScheduleDiagnosticsView: View {
    @Environment(ReminderStore.self) private var store
    @Environment(AlertCoordinator.self) private var coordinator
    @Environment(AppSettings.self) private var settings
    @Environment(TimerController.self) private var timers

    @State private var pending: [UNNotificationRequest] = []

    var body: some View {
        List {
            Section("Plan") {
                LabeledContent("Notifications", value: "\(coordinator.notificationAccess)")
                LabeledContent("Alarms", value: "\(coordinator.alarmAccess)")
                LabeledContent("Location", value: "\(coordinator.locationAccess)")
                LabeledContent("Alerts planned", value: "\(coordinator.lastPlan?.alerts.count ?? 0)")
                LabeledContent("Slots used", value: "\(coordinator.lastPlan?.notificationRequestCount ?? 0)")
                LabeledContent("Alarms planned", value: "\(coordinator.lastPlan?.alarmCount ?? 0)")
                LabeledContent("Alarms refused", value: "\(coordinator.refusedAlarmCount)")
                LabeledContent("Left out", value: "\(coordinator.lastPlan?.droppedCount ?? 0)")
                LabeledContent("Pending in iOS", value: "\(pending.count)")
                if let problem = coordinator.lastNotificationProblem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            Section {
                Button("Add a Reminder That Nags", action: addNaggingReminder)
                Button("Add a Test Alarm") { addTestAlarm() }
                Button("Add a Test Place at Apple Park", action: addTestPlace)
                Button("Start a 5-Second Timer") {
                    Task { await timers.startQuick(duration: 5, message: "Test finished", title: "Test") }
                }
            } footer: {
                Text("The reminders go off at the next full minute. The nagging one repeats every minute for 3 minutes until you mark it done.")
            }
            Section("Pending") {
                ForEach(pending, id: \.identifier) { request in
                    VStack(alignment: .leading) {
                        Text(request.content.title)
                        Text(nextDate(of: request))
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                        Text(request.content.body)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Schedule")
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
        }
        .onAppear(perform: refresh)
    }

    private func nextDate(of request: UNNotificationRequest) -> String {
        let next = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        return next?.formatted(date: .abbreviated, time: .standard) ?? "No date"
    }

    private func refresh() {
        Task {
            await coordinator.settle()
            pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
                .sorted { nextDate(of: $0) < nextDate(of: $1) }
        }
    }

    private func addTestAlarm() {
        var spec = settings.newReminder(title: "Test alarm", start: LocalDateTime(Date.now.addingTimeInterval(60), calendar: store.calendar))
        spec.alertStyle = .alarm
        store.save(spec)
        refresh()
    }

    private func addTestPlace() {
        var spec = settings.newReminder(title: "Place test")
        spec.trigger = .location(LocationTrigger(latitude: 37.3349, longitude: -122.009, radius: 300, placeName: "Apple Park"))
        store.save(spec)
        refresh()
    }

    private func addNaggingReminder() {
        let calendar = store.calendar
        let start = LocalDateTime(Date.now.addingTimeInterval(60), calendar: calendar)
        var spec = settings.newReminder(title: "Nagging test")
        spec.notes = "- [ ] Touch and hold the notification\n- [ ] Tick this item"
        spec.trigger = .time(TimeTrigger(start: start, nag: Nag(intervalMinutes: 1, maxDurationMinutes: 3)))
        store.save(spec)
        refresh()
    }
}
#endif
