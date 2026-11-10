import SwiftUI

extension View {
    /// Glass behind the title and buttons at the top and the bars at the bottom, so the list scrolls under them
    /// rather than straight up against them. The same on every tab, so switching tabs looks seamless.
    func glassBars() -> some View {
        scrollEdgeEffectStyle(.hard, for: .all)
    }
}
