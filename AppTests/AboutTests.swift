import Foundation
import Testing
@testable import Nudge

/// Runs inside the app, so `Bundle.main` is the app bundle.
struct AboutTests {
    @Test func thePrivacyPolicyShipsWithTheApp() throws {
        let policy = try #require(PrivacyPolicy.load())
        #expect(policy.sections.contains { $0.heading == "Permissions, and why Nudge asks" })
        #expect(policy.sections.contains { $0.heading == "Contact" && $0.body.contains("github.com/abankar1/Evoke/issues") })
        // Text left to fill in before release, like SUPPORT_EMAIL, TODO or [Company], would ship as it is.
        for section in policy.sections {
            let text = section.heading + "\n" + section.body
            #expect(!text.contains(#/\b[A-Z]+(_[A-Z]+)+\b|\bTODO\b|\bTBD\b|\[[A-Za-z ]+\]/#), "\(section.heading)")
        }
    }

    @Test func headingsSplitTheTextAndTheTitleIsLeftOut() {
        let policy = PrivacyPolicy(markdown: "# Title\n\nDated.\n\n## One\n\nFirst.\n\n- **A**: why\n- B\n\n## Two\n\nSecond.\n")
        #expect(policy.sections == [
            PrivacyPolicy.Section(heading: "", body: "Dated."),
            PrivacyPolicy.Section(heading: "One", body: "First.\n\n• **A**: why\n• B"),
            PrivacyPolicy.Section(heading: "Two", body: "Second."),
        ])
    }

    /// An extension has to carry the same version as the app it's in.
    @Test(arguments: ["Widgets.appex", "NotificationContent.appex"])
    func extensionsCarryTheAppsVersion(name: String) throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugIns.appending(path: name)))
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            let version = bundle.object(forInfoDictionaryKey: key) as? String
            #expect(version == Bundle.main.object(forInfoDictionaryKey: key) as? String)
            #expect(version?.contains("$(") == false)
        }
    }
}
