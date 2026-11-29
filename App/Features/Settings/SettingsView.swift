import EvokeCore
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
                    // Before iOS 26.1 there are no alarms, so nothing to choose.
                    if AlarmSupport.isAvailable {
                        Picker("Alert", selection: $settings.defaultAlertStyle) {
                            Text("Notification").tag(AlertStyle.notification)
                            Text("Alarm").tag(AlertStyle.alarm)
                        }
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
                DoneAnimationSection()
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
                    if #available(iOS 26.1, *) {
                        NavigationLink("AlarmKit Lab") {
                            AlarmLabView()
                        }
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

/// How a reminder marked done leaves the list, with a made-up one to try it on.
private struct DoneAnimationSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Picker("Animation", selection: $settings.doneAnimation) {
                ForEach(DoneAnimation.allCases) { Text($0.name).tag($0) }
            }
            DoneAnimationSample(style: settings.doneAnimation)
        } header: {
            Text("Marking Done")
        } footer: {
            Text(settings.doneAnimation.note)
                .contentTransition(.opacity)
        }
    }
}

/// A made-up reminder to try the chosen animation on. It plays once when the animation is chosen, and again on a tap,
/// then comes back ready for another go.
private struct DoneAnimationSample: View {
    let style: DoneAnimation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var strike: StrikePhase?
    @State private var isFalling = false
    @State private var isPlaying = false

    var body: some View {
        let isTicked = strike?.isTicked ?? isFalling
        let isStruck = strike?.isStruck ?? false
        HStack(spacing: 12) {
            DoneCircle(style: style, isTicked: isTicked)
                .font(.title2)
                .foregroundStyle(Theme.Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                // As in the list, coloured as a view, so the line through it matches.
                Text("Water the plants")
                    .struck(isStruck)
                    .foregroundStyle((style == .strikeOff ? isStruck : isTicked) ? .secondary : .primary)
                Text("Tap to try it")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .modifier(FallAway(isFalling: isFalling))
        .modifier(StrikeAway(phase: strike))
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        // Once the menu it was chosen from has closed.
        .onChange(of: style) { play(after: .milliseconds(350)) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows how a reminder leaves the list when it's marked done.")
    }

    private func play() { play(after: .zero) }

    private func play(after delay: Duration) {
        guard !isPlaying else { return }
        isPlaying = true
        Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            Haptics.done()
            var still = Transaction()
            still.disablesAnimations = true
            if reduceMotion {
                // As in the list, nothing moves: it's just done for a moment.
                withTransaction(still) { strike = style == .strikeOff ? .struck : .ticked }
                try? await Task.sleep(for: .seconds(1))
                withTransaction(still) { strike = nil }
            } else {
                switch style {
                case .strikeOff:
                    await StrikeOff.play { strike = $0 }
                case .fallAway:
                    withAnimation(.easeIn(duration: FallAway.duration)) { isFalling = true }
                    try? await Task.sleep(for: .seconds(FallAway.duration))
                }
                try? await Task.sleep(for: .milliseconds(600))
                // Back again, open, fading in where it was.
                withTransaction(still) {
                    if strike != nil { strike = .landing }
                }
                withAnimation(.easeOut(duration: 0.3)) {
                    strike = nil
                    isFalling = false
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            isPlaying = false
        }
    }
}

/// The quick reminder toolbar's settings. A view of its own, so turning the toolbar on or off redraws just this.
private struct QuickReminderToolbarSection: View {
    @Environment(AppSettings.self) private var settings
    /// The switch as shown. It moves at once, the screen follows, and only then is the setting saved and the
    /// Reminders screen changed, so nothing behind it holds up the animation.
    @State private var isOn = true
    /// Whether the times are listed. It follows the switch a moment later, once the note has changed.
    @State private var showsTimes = true
    @State private var hasAppeared = false

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Show Quick Reminder Toolbar", isOn: $isOn.animation(.smooth(duration: 0.25)))
                .onAppear {
                    guard !hasAppeared else { return }
                    hasAppeared = true
                    isOn = settings.showsQuickReminder
                    showsTimes = isOn
                }
                .onChange(of: isOn) { _, on in follow(on) }
                // Reset Settings, or a change from elsewhere.
                .onChange(of: settings.showsQuickReminder) { _, on in
                    guard on != isOn else { return }
                    isOn = on
                    showsTimes = on
                }
        } header: {
            Text("Quick Reminder Toolbar")
        } footer: {
            Text(isOn
                ? "Quick Reminder Toolbar is shown on the Reminders screen."
                : "Quick Reminder Toolbar is hidden from the Reminders screen. Tap + there to add a reminder.")
                .contentTransition(.opacity)
        }
        // Its times, named as its buttons are, in a section of their own so they come and go as one.
        if showsTimes {
            Section {
                Picker("This evening", selection: $settings.eveningHour) {
                    ForEach(16...22, id: \.self) { Text(Self.hourName($0)).tag($0) }
                }
                Picker("Tomorrow", selection: $settings.morningHour) {
                    ForEach(5...11, id: \.self) { Text(Self.hourName($0)).tag($0) }
                }
            } footer: {
                Text("The times its “This evening” and “Tomorrow” buttons add a reminder at.")
            }
        }
    }

    /// The note has already changed. Next the times slide in or out, and last of all the setting is saved.
    private func follow(_ on: Bool) {
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard isOn == on else { return }
            withAnimation(.smooth(duration: 0.35)) { showsTimes = on }
            try? await Task.sleep(for: .milliseconds(400))
            guard isOn == on, settings.showsQuickReminder != on else { return }
            settings.showsQuickReminder = on
        }
    }

    /// An hour of the day, written the way this device writes times.
    private static func hourName(_ hour: Int) -> String {
        Calendar.current.date(from: DateComponents(hour: hour))?.formatted(date: .omitted, time: .shortened) ?? "\(hour):00"
    }
}
