import EvokeCore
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
    @State private var showsRestoreFailure = false

    var body: some View {
        tabs
        .sheet(item: popupHere) { reference in
            AlertPopupView(reference: reference)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Inactive is a window on its way in or out, or partly covered, and still counts as on screen.
            switch phase {
            case .active: coordinator.windowBecameActive(windowID)
            case .background: coordinator.windowWentToBackground(windowID)
            default: break
            }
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
            Button("Restore", role: .destructive) { restore(file) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text("It has \(file.reminders.count) reminders and \(file.timers.count) timers. Your current ones are backed up first, so you can go back.")
        }
        .alert("Couldn't Restore That Backup", isPresented: $showsRestoreFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your current reminders and timers couldn't be backed up first, so nothing was replaced. Check there's free space on this device, then try again.")
        }
        .alert("Couldn't Open That File", isPresented: $showsUnreadableFile) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("It may be damaged, or from a newer version of Evoke.")
        }
    }

    private var sharedFileTitle: String {
        "Add \"\(sharedFile?.reminders.first?.title ?? "Reminder")\"?"
    }

    /// The pop-up, if it belongs to this window. Only one window owns it at a time, so two can never show it at once.
    /// The three tabs. iOS 18 turns them into a sidebar on iPad; iOS 17 has no tab sidebar, so iPad gets the tab bar.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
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
        } else {
            TabView {
                RemindersView()
                    .tabItem { Label("Reminders", systemImage: "bell") }
                TimersView()
                    .tabItem { Label("Timers", systemImage: "timer") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
    }

    private var popupHere: Binding<AlertReference?> {
        Binding {
            coordinator.popupWindow == windowID ? coordinator.popup : nil
        } set: { popup in
            // A window that's just lost the pop-up to another closes its sheet, and that mustn't clear it for both.
            if popup != nil || coordinator.popupWindow == windowID { coordinator.popup = popup }
        }
    }

    /// Restores an opened backup. If the current data can't be saved first, nothing is replaced and the user is told.
    private func restore(_ file: BackupEnvelope) {
        do {
            try backups.replaceEverything(with: file)
        } catch {
            showsRestoreFailure = true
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
