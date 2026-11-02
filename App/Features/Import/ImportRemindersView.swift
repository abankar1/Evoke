import ReminderCore
import SwiftUI

/// Copies chosen reminders from Apple's Reminders. Anything already here is left unticked.
struct ImportRemindersView: View {
    private enum Stage {
        case asking, denied, choosing, finished(Int)
    }

    @Environment(ReminderStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL

    @State private var stage = Stage.asking
    @State private var candidates: [ImportCandidate] = []
    @State private var chosen: Set<String> = []

    var body: some View {
        Group {
            switch stage {
            case .asking:
                ProgressView()
            case .denied:
                ContentUnavailableView {
                    Label("Reminders Access Is Off", systemImage: "lock")
                } description: {
                    Text("Nudge needs access to read your reminders. It won't change them.")
                } actions: {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            case .choosing:
                choices
            case .finished(let count):
                ContentUnavailableView(
                    count == 1 ? "Imported 1 Reminder" : "Imported \(count) Reminders", systemImage: "checkmark.circle",
                    description: Text("Your reminders in Apple's app are unchanged."))
            }
        }
        .navigationTitle("Import Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private var choices: some View {
        if candidates.isEmpty {
            ContentUnavailableView("Nothing to Import", systemImage: "tray", description: Text("Apple's Reminders has nothing left to do."))
        } else {
            let lists = Dictionary(grouping: candidates, by: \.listName)
            List {
                ForEach(lists.keys.sorted(), id: \.self) { name in
                    Section(name) {
                        ForEach(lists[name] ?? []) { candidate in
                            SelectionRow(candidate.spec.title, isSelected: chosen.contains(candidate.id)) {
                                if !chosen.insert(candidate.id).inserted { chosen.remove(candidate.id) }
                            }
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", action: importChosen)
                        .disabled(chosen.isEmpty)
                }
            }
        }
    }

    private func load() async {
        do {
            let importer = RemindersImporter()
            try await importer.requestAccess()
            candidates = await importer.candidates(morningHour: settings.morningHour)
            let existing = Set(store.reminders().map(\.title))
            chosen = Set(candidates.filter { !existing.contains($0.spec.title) }.map(\.id))
            stage = .choosing
        } catch {
            stage = .denied
        }
    }

    private func importChosen() {
        let picked = candidates.filter { chosen.contains($0.id) }
        for candidate in picked {
            var spec = candidate.spec
            spec.alertStyle = settings.defaultAlertStyle
            spec.soundID = settings.defaultSoundID
            spec.snoozeMinutes = settings.defaultSnoozeMinutes
            store.save(spec)
        }
        stage = .finished(picked.count)
    }
}
