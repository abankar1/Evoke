import SwiftUI
import TipKit

extension View {
    /// Glass behind the title and buttons at the top and the bars at the bottom, so the list scrolls under them
    /// rather than straight up against them. The same on every tab, so switching tabs looks seamless.
    func glassBars() -> some View {
        scrollEdgeEffectStyle(.hard, for: .all)
    }
}

extension TipView {
    /// A tip card on glass, like the bars, rather than a solid card.
    func glassTip() -> some View {
        tipBackground(.clear)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}
