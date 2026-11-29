#if DEBUG
import AlarmKit
import SwiftUI

@available(iOS 26.1, *)
struct AlarmLabView: View {
    @State private var lab = AlarmLab()
    @State private var note = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            statusSection
            experimentsSection
            alarmsSection
            logSection
        }
        .navigationTitle("AlarmKit Lab")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: LabLog.fileURL) {
                    Label("Share Log", systemImage: "square.and.arrow.up")
                }
            }
        }
        .task { await lab.watchAlarms() }
        .task { await lab.watchAuthorization() }
        // The screen has to stay on for a ring to be timed: a suspended app gets no alarm updates.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        // Buttons pressed on the Lock Screen log from an intent, outside this view.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { lab.refreshLog() }
        }
    }

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Alarm permission", value: "\(lab.authorization)")
            LabeledContent("App Group", value: lab.appGroupStatus)
            if lab.authorization != .authorized {
                Button("Ask for Permission") {
                    Task { await lab.requestAuthorization() }
                }
            }
        }
    }

    private var experimentsSection: some View {
        Section("Experiments") {
            ForEach(AlarmExperiment.allCases) { experiment in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(experiment.title)
                            .font(.headline)
                        Text(experiment.instructions)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Run") {
                        Task { await lab.run(experiment) }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Run \(experiment.title)")
                    .disabled(lab.isMeasuringLimit)
                }
            }
        }
    }

    private var alarmsSection: some View {
        Section("Alarms") {
            if lab.alarms.isEmpty {
                Text("None scheduled")
                    .foregroundStyle(.secondary)
            }
            ForEach(lab.alarms.prefix(20)) { alarm in
                LabeledContent(alarm.id.short, value: "\(alarm.state)")
                    .swipeActions(edge: .leading) {
                        Button("Pause") { lab.pause(alarm.id) }
                        Button("Resume") { lab.resume(alarm.id) }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Cancel", role: .destructive) { lab.cancel(alarm.id) }
                        Button("Stop") { lab.stop(alarm.id) }
                    }
            }
            if !lab.alarms.isEmpty {
                Button("Cancel All", role: .destructive) { lab.cancelAll() }
            }
        }
    }

    private var logSection: some View {
        Section("Log") {
            HStack {
                TextField("Add a note", text: $note)
                Button("Add") {
                    lab.addNote(note)
                    note = ""
                }
                .disabled(note.isEmpty)
            }
            ForEach(Array(lab.log.suffix(100).enumerated().reversed()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            Button("Clear Log", role: .destructive) { lab.clearLog() }
        }
    }
}

#Preview {
    if #available(iOS 26.1, *) {
        NavigationStack {
            AlarmLabView()
        }
    }
}
#endif
