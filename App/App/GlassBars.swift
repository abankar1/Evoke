import SwiftUI
import TipKit

extension View {
    /// A soft edge top and bottom, with no band behind the bars, so the buttons at the top and the tab bar float as
    /// glass over the list as it scrolls under them. The same on every tab, so switching tabs looks seamless.
    func glassBars() -> some View {
        scrollEdgeEffectStyle(.soft, for: .all)
    }
}

extension TipView {
    /// A tip card floating on glass, like the tab bar, rather than a solid card.
    func glassTip() -> some View {
        tipBackground(.clear)
            .floatingGlass(in: .rect(cornerRadius: Theme.Radius.panel))
    }
}

extension View {
    /// Glass that floats over the list: frosted underneath so what scrolls behind it doesn't fight with its text,
    /// and a soft shadow to lift it off the page.
    func floatingGlass(in shape: some Shape, interactive: Bool = false) -> some View {
        background(Theme.Glass.material, in: shape)
            .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            .shadow(color: Theme.Glass.shadow, radius: Theme.Glass.shadowRadius, y: Theme.Glass.shadowOffset)
    }
}
