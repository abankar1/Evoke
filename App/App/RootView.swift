import ReminderCore
import SwiftUI

/// A tab bar on iPhone and a sidebar on iPad.
struct RootView: View {
    @Environment(AlertCoordinator.self) private var coordinator
    @Environment(ReminderStore.self) private var store
    @Environment(BackupService.self) private var backups
    @Environment(\.scenePhase) private var scenePhase

    /// Tells this window apart from others on an iPad, so only one of them shows the pop-up.
    @State private var windowID = UUID()
    @State private var sharedFile: BackupEnvelope?
    @State private var backupFile: BackupEnvelope?
    @State private var showsUnreadableFile = false

    var body: some View {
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
        .sheet(item: popupHere) { reference in
            AlertPopupView(reference: reference)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { coordinator.activeWindow = windowID }
        }
        .onDisappear {
            coordinator.windowClosed(windowID)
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

    /// The pop-up, if it belongs to this window.
    private var popupHere: Binding<AlertReference?> {
        Binding {
            let owner = coordinator.popupWindow
            return owner == nil || owner == windowID ? coordinator.popup : nil
        } set: {
            coordinator.popup = $0
        }
    }

    private var isShowingSharedFile: Binding<Bool> {
        Binding { sharedFile != nil } set: { if !$0 { sharedFile = nil } }
    }

    private var isShowingBackupFile: Binding<Bool> {
        Binding { backupFile != nil } set: { if !$0 { backupFile = nil } }
    }

    /// A reminder or backup opened from Mail, Files, AirDrop and so on.
    private func open(_ url: URL) {
        // Only files are opened this way. Any other link, such as one using the app's own scheme, has nothing to read.
        guard url.isFileURL else { return }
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
