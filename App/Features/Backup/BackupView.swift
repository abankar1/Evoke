import ReminderCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @Environment(BackupService.self) private var backups
    @Environment(AppSettings.self) private var settings

    @State private var pendingRestore: URL?
    @State private var showsFilePicker = false
    /// True while the ring turns around the icon, before the new backup is added to the list.
    @State private var isBackingUp = false
    @State private var problem: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            // First, so it's in view without scrolling past every backup under Restore.
            Section {
                Toggle("Back Up Every Day", isOn: $settings.autoBackupEnabled)
            } header: {
                Text("Automatic")
            } footer: {
                Text("Keeps the last \(BackupService.keptBackups) backups.")
            }

            Section {
                Button(action: backUpNow) {
                    Label {
                        Text("Back Up Now")
                    } icon: {
                        BackupIcon(isSpinning: isBackingUp)
                    }
                }
                if let latest = backups.backups.first {
                    ShareLink(item: latest) {
                        Label("Send Latest Backup", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("Send a backup by Mail or AirDrop, or save it to Files, to keep a copy off this device.")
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
        .alert("That Didn't Work", isPresented: isShowingProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    /// Saving takes a moment at most, so the ring turns briefly first to show something happened, then the new
    /// backup slides in at the top of the list.
    private func backUpNow() {
        // Not disabled while it turns, which would grey the ring out. A second tap just does nothing.
        guard !isBackingUp else { return }
        isBackingUp = true
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            withAnimation { attempt { try backups.backUpNow() } }
            isBackingUp = false
        }
    }

    private var isConfirmingRestore: Binding<Bool> {
        Binding { pendingRestore != nil } set: { if !$0 { pendingRestore = nil } }
    }

    private var isShowingProblem: Binding<Bool> {
        Binding { problem != nil } set: { if !$0 { problem = nil } }
    }

    private func name(of backup: URL) -> String {
        backup.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Evoke Backup ", with: "")
    }

    private func attempt(_ action: () throws -> some Any) {
        do {
            _ = try action()
        } catch BackupCodec.Failure.unsupportedVersion {
            problem = "That backup was made by a newer version of Evoke."
        } catch {
            problem = "The file couldn't be read or written. \(error.localizedDescription)"
        }
    }
}

/// The backup symbol, with a ring that turns around it while a backup is being made.
private struct BackupIcon: View {
    let isSpinning: Bool
    @State private var angle = Angle.zero

    var body: some View {
        Image(systemName: "externaldrive.badge.plus")
            // Smaller while the ring turns, so the ring has room around it.
            .scaleEffect(isSpinning ? 0.7 : 1)
            .animation(.spring(duration: 0.3), value: isSpinning)
            .overlay {
                Circle()
                    .trim(from: 0, to: 0.7)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 34, height: 34)
                    .rotationEffect(angle)
                    .opacity(isSpinning ? 1 : 0)
            }
            .onChange(of: isSpinning) { _, isSpinning in
                if isSpinning {
                    angle = .zero
                    withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = .degrees(360) }
                } else {
                    // Set without animation, which also ends the repeating one.
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { angle = .zero }
                }
            }
            .accessibilityHidden(true)
    }
}
