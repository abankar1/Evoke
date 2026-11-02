import ReminderCore
import SwiftUI

/// A tab bar on iPhone and a sidebar on iPad.
struct RootView: View {
    @Environment(AlertCoordinator.self) private var coordinator
    @Environment(ReminderStore.self) private var store
    @Environment(BackupService.self) private var backups

    @State private var sharedFile: BackupEnvelope?
    @State private var backupFile: BackupEnvelope?
    @State private var showsUnreadableFile = false

    var body: some View {
        @Bindable var coordinator = coordinator
        TabView {
            Tab("Reminders", systemImage: "bell") {
                RemindersView()
            }
            Tab("Timers", systemImage: "timer") {
                TimersView()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(item: $coordinator.popup) { reference in
            AlertPopupView(reference: reference)
        }
        .onOpenURL(perform: open)
        .alert(sharedFileTitle, isPresented: isShowingSharedFile, presenting: sharedFile) { file in
            Button("Add") { store.addShared(file) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text(ShareFormatter.text(for: file.reminders[0], calendar: store.calendar, locale: .current))
        }
        .alert("Replace Everything With This Backup?", isPresented: isShowingBackupFile, presenting: backupFile) { file in
            Button("Restore", role: .destructive) { backups.restore(file) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text("It has \(file.reminders.count) reminders and \(file.timers.count) timers. Your current ones are backed up first, so you can go back.")
        }
        .alert("Couldn't Open That File", isPresented: $showsUnreadableFile) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("It may be damaged, or from a newer version of Nudge.")
        }
    }

    private var sharedFileTitle: String {
        "Add \"\(sharedFile?.reminders.first?.title ?? "Reminder")\"?"
    }

    private var isShowingSharedFile: Binding<Bool> {
        Binding { sharedFile != nil } set: { if !$0 { sharedFile = nil } }
    }

    private var isShowingBackupFile: Binding<Bool> {
        Binding { backupFile != nil } set: { if !$0 { backupFile = nil } }
    }

    /// A reminder or backup opened from Mail, Files, AirDrop and so on.
    private func open(_ url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let envelope = try? BackupCodec.decode(data) else {
            showsUnreadableFile = true
            return
        }
        if envelope.kind == .backup {
            backupFile = envelope
        } else if envelope.reminders.isEmpty {
            showsUnreadableFile = true
        } else {
            sharedFile = envelope
        }
    }
}
