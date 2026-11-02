import ReminderCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @Environment(BackupService.self) private var backups
    @Environment(AppSettings.self) private var settings

    @State private var pendingRestore: URL?
    @State private var showsFilePicker = false
    @State private var showsFolderPicker = false
    @State private var problem: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Button("Back Up Now", systemImage: "externaldrive.badge.plus") {
                    attempt { try backups.backUpNow() }
                }
                if let latest = backups.backups.first {
                    ShareLink(item: latest) {
                        Label("Send Latest Backup", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("Send a backup by Mail or AirDrop, or save it to Files, to keep a copy off this device.")
            }

            Section {
                Toggle("Back Up Every Day", isOn: $settings.autoBackupEnabled)
                Button {
                    showsFolderPicker = true
                } label: {
                    LabeledContent("Also Save To", value: backups.chosenFolderName ?? "Choose Folder")
                }
                if backups.chosenFolderName != nil {
                    Button("Stop Saving There", role: .destructive) { backups.forgetFolder() }
                }
            } header: {
                Text("Automatic")
            } footer: {
                if let folderProblem = backups.folderProblem {
                    Text(folderProblem)
                } else {
                    Text("Keeps the last \(BackupService.keptBackups) backups. Choose a folder in iCloud Drive to have them leave this device too.")
                }
            }

            Section("Restore") {
                ForEach(backups.backups, id: \.self) { backup in
                    Button(name(of: backup)) { pendingRestore = backup }
                }
                Button("Restore from File", systemImage: "folder") { showsFilePicker = true }
            }
        }
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { backups.refreshList() }
        .confirmationDialog(
            "Replace everything with this backup?", isPresented: isConfirmingRestore, titleVisibility: .visible,
            presenting: pendingRestore
        ) { backup in
            Button("Restore", role: .destructive) {
                attempt { try backups.restore(from: backup) }
            }
        } message: { _ in
            Text("Your current reminders and timers are backed up first, so you can go back.")
        }
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.reminderBackup]) { result in
            if case .success(let url) = result { pendingRestore = url }
        }
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { backups.chooseFolder(url) }
        }
        .alert("That Didn't Work", isPresented: isShowingProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var isConfirmingRestore: Binding<Bool> {
        Binding { pendingRestore != nil } set: { if !$0 { pendingRestore = nil } }
    }

    private var isShowingProblem: Binding<Bool> {
        Binding { problem != nil } set: { if !$0 { problem = nil } }
    }

    private func name(of backup: URL) -> String {
        backup.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Nudge Backup ", with: "")
    }

    private func attempt(_ action: () throws -> some Any) {
        do {
            _ = try action()
        } catch BackupCodec.Failure.unsupportedVersion {
            problem = "That backup was made by a newer version of Nudge."
        } catch {
            problem = "The file couldn't be read or written. \(error.localizedDescription)"
        }
    }
}
