import Foundation
import ReminderCore
import Testing
@testable import Evoke

@MainActor
struct SettingsResetTests {
    let defaults: UserDefaults
    let settings: AppSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        settings = AppSettings(defaults: defaults)
    }

    @Test func theQuickReminderFieldShowsUntilItsTurnedOff() {
        #expect(settings.showsQuickReminder)
        settings.showsQuickReminder = false
        #expect(!AppSettings(defaults: defaults).showsQuickReminder)
    }

    @Test func aReminderIsStruckOffUntilAnotherAnimationIsChosen() {
        #expect(settings.doneAnimation == .strikeOff)
        settings.doneAnimation = .fallAway
        #expect(AppSettings(defaults: defaults).doneAnimation == .fallAway)
    }

    @Test func resetPutsEverySettingBackAndKeepsWhatIsntOne() {
        let backedUp = Date(timeIntervalSince1970: 1_800_000_000)
        settings.defaultSoundID = "something-else"
        settings.defaultAlertStyle = .alarm
        settings.defaultSnoozeMinutes = 60
        settings.morningHour = 6
        settings.eveningHour = 21
        settings.autoBackupEnabled = false
        settings.showsQuickReminder = false
        settings.doneAnimation = .fallAway
        settings.reminderListShow = .done
        settings.reminderCategoryFilter = UUID()
        settings.quickTimers = Array(QuickTimerPreset.defaults.prefix(1))
        settings.lastBackupDate = backedUp

        settings.resetToDefaults()

        for current in [settings, AppSettings(defaults: defaults)] {
            #expect(current.defaultSoundID == SoundID.appDefault)
            #expect(current.defaultAlertStyle == .notification)
            #expect(current.defaultSnoozeMinutes == 10)
            #expect(current.morningHour == 9)
            #expect(current.eveningHour == 18)
            #expect(current.autoBackupEnabled)
            #expect(current.showsQuickReminder)
            #expect(current.doneAnimation == .strikeOff)
            #expect(current.reminderListShow == .all)
            #expect(current.reminderCategoryFilter == nil)
            #expect(current.quickTimers == QuickTimerPreset.defaults)
            // When the last backup was made isn't a setting, and forgetting it would back up again straight away.
            #expect(current.lastBackupDate == backedUp)
        }
    }
}
