import ReminderCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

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
                Section {
                    Picker("Morning", selection: $settings.morningHour) {
                        ForEach(5...11, id: \.self) { Text(hourName($0)).tag($0) }
                    }
                    Picker("Evening", selection: $settings.eveningHour) {
                        ForEach(16...22, id: \.self) { Text(hourName($0)).tag($0) }
                    }
                } header: {
                    Text("Quick Times")
                } footer: {
                    Text("Used by “This evening” and “Tomorrow” when adding a reminder.")
                }
                Section("About") {
                    NavigationLink("Help") {
                        HelpView()
                    }
                    NavigationLink("Privacy Policy") {
                        PrivacyPolicyView()
                    }
                    LabeledContent("Version", value: version)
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
            .glassBars()
        }
    }

    private func hourName(_ hour: Int) -> String {
        Calendar.current.date(from: DateComponents(hour: hour))?.formatted(date: .omitted, time: .shortened) ?? "\(hour):00"
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
