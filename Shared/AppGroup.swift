import Foundation

enum AppGroup {
    static let identifier = "group.com.akshaybankar.Nudge"

    /// Nil only when the signed build is missing the App Group entitlement.
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}
