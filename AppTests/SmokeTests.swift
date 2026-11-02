import Foundation
import ReminderCore
import Testing
@testable import Nudge

/// Runs inside the app, so `Bundle.main` is the app bundle.
struct SmokeTests {
    @Test func soundsLandFlatAtTheBundleRoot() throws {
        let catalog = try #require(Bundle.main.url(forResource: "sounds", withExtension: "json"))
        let data = try Data(contentsOf: catalog)
        #expect(!data.isEmpty)
        #expect(Bundle.main.url(forResource: "bell-classic", withExtension: "caf") != nil)
    }

    @Test func theEnginePackageIsLinked() {
        #expect(TimerMath.clock(65) == "1:05")
    }

    /// A misspelled name wouldn't fail in the Lab: iOS would quietly play the default sound.
    @Test(arguments: [AlarmExperiment.alarmSoundFile, AlarmExperiment.shortSoundFile])
    func theLabsSoundsExist(file: String) {
        #expect(Bundle.main.url(forResource: file, withExtension: nil) != nil)
    }

    /// Without this framework the extension crashes as it opens, and the notification shows an empty panel. It still builds.
    @Test func theChecklistExtensionLinksItsFramework() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let binary = try Data(contentsOf: plugIns.appending(path: "NotificationContent.appex/NotificationContent.debug.dylib"))
        #expect(binary.range(of: Data("UserNotificationsUI.framework/UserNotificationsUI".utf8)) != nil)
    }

    /// A category the extension doesn't list just shows the plain notification, with no checklist and no error.
    @Test func theChecklistExtensionTakesBothChecklistCategories() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugIns.appending(path: "NotificationContent.appex")))
        let attributes = (bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])?["NSExtensionAttributes"] as? [String: Any]
        let categories = try #require(attributes?["UNNotificationExtensionCategory"] as? [String])
        #expect(Set(categories) == [NotificationBuilder.checklistCategory, NotificationBuilder.placeChecklistCategory])
    }
}
