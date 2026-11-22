import ReminderCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var confirmsReset = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section("Organize") {
                    NavigationLink("Categories") {
                        CategoriesView()
                    }
                    NavigationLink("Import from Reminders") {
                        ImportRemindersView()
                    }
                    NavigationLink("Backups") {
                        BackupView()
                    }
                }
                Section {
                    Picker("Alert", selection: $settings.defaultAlertStyle) {
                        Text("Notification").tag(AlertStyle.notification)
                        Text("Alarm").tag(AlertStyle.alarm)
                    }
                    NavigationLink {
                        SoundPickerView(selection: $settings.defaultSoundID)
                    } label: {
                        LabeledContent("Sound", value: SoundCatalog.shared.name(id: settings.defaultSoundID))
                    }
                    Picker("Snooze For", selection: $settings.defaultSnoozeMinutes) {
                        ForEach(SnoozeChoice.quickMinutes, id: \.self) { minutes in
                            Text(RuleDescriber.duration(minutes: minutes)).tag(minutes)
                        }
                    }
                } header: {
                    Text("New Reminders")
                }
                QuickReminderToolbarSection()
                Section("About") {
                    NavigationLink("Help") {
                        HelpView()
                    }
                    NavigationLink("Privacy Policy") {
                        PrivacyPolicyView()
                    }
                    LabeledContent("Version", value: version)
                }
                Section {
                    Button("Reset Settings", role: .destructive) { confirmsReset = true }
                } footer: {
                    Text("Reset puts these settings, the Reminders filter and the quick timers back as they were. Your reminders, timers and backups stay.")
                }
                #if DEBUG
                Section("Diagnostics") {
                    NavigationLink("Schedule") {
                        ScheduleDiagnosticsView()
                    }
                    NavigationLink("AlarmKit Lab") {
                        AlarmLabView()
                    }
                }
                #endif
            }
            .navigationTitle("Settings")
            .confirmationDialog("Reset all settings?", isPresented: $confirmsReset, titleVisibility: .visible) {
                Button("Reset Settings", role: .destructive) {
                    withAnimation { settings.resetToDefaults() }
                }
            }
            .glassBars()
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// The quick reminder toolbar's settings. A view of its own, so turning the toolbar on or off redraws just this.
private struct QuickReminderToolbarSection: View {
    @Environment(AppSettings.self) private var settings
    /// Whether the times are listed. It follows the switch a moment later, so the note under the section changes
    /// first and the rows then slide in or out.
    @State private var showsTimes: Bool?

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Show Quick Reminder Toolbar", isOn: $settings.showsQuickReminder)
                .onAppear { showsTimes = settings.showsQuickReminder }
                .onChange(of: settings.showsQuickReminder) { _, shows in
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        // Unless it's been switched back meanwhile.
                        guard settings.showsQuickReminder == shows else { return }
                        withAnimation(.smooth(duration: 0.3)) { showsTimes = shows }
                    }
                }
            // Its times, named as its buttons are, and only while it's there to use them.
            if showsTimes ?? settings.showsQuickReminder {
                Picker("This evening", selection: $settings.eveningHour) {
                    ForEach(16...22, id: \.self) { Text(Self.hourName($0)).tag($0) }
                }
                Picker("Tomorrow", selection: $settings.morningHour) {
                    ForEach(5...11, id: \.self) { Text(Self.hourName($0)).tag($0) }
                }
            }
        } header: {
            Text("Quick Reminder Toolbar")
        } footer: {
            if settings.showsQuickReminder {
                Text("Quick Reminder Toolbar is shown on the Reminders screen. Its “This evening” and “Tomorrow” buttons add a reminder at these times.")
            } else {
                Text("Quick Reminder Toolbar is hidden from the Reminders screen. Tap + there to add a reminder.")
            }
        }
    }

    /// An hour of the day, written the way this device writes times.
    private static func hourName(_ hour: Int) -> String {
        Calendar.current.date(from: DateComponents(hour: hour))?.formatted(date: .omitted, time: .shortened) ?? "\(hour):00"
    }
}
