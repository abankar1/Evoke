import SwiftUI
import TipKit

extension View {
    /// A soft edge top and bottom, with no band behind the bars, so the buttons at the top and the tab bar float as
    /// glass over the list as it scrolls under them. The same on every tab, so switching tabs looks seamless. Before
    /// iOS 26 the bars keep the system's own look.
    @ViewBuilder func glassBars() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }

    /// A bar along the bottom that the list scrolls under. iOS 26 also softens the list's edge behind it; before
    /// that it's a plain inset, and the bar's own frosted background keeps it readable.
    @ViewBuilder func bottomBar(@ViewBuilder _ bar: () -> some View) -> some View {
        let bar = bar()
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom) { bar }
        } else {
            safeAreaInset(edge: .bottom) { bar }
        }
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
    /// and a soft shadow to lift it off the page. Before iOS 26, which has no glass, the frosting alone.
    @ViewBuilder func floatingGlass(in shape: some Shape, interactive: Bool = false) -> some View {
        let frosted = background(Theme.Glass.material, in: shape)
        if #available(iOS 26.0, *) {
            frosted
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .shadow(color: Theme.Glass.shadow, radius: Theme.Glass.shadowRadius, y: Theme.Glass.shadowOffset)
        } else {
            frosted
                .shadow(color: Theme.Glass.shadow, radius: Theme.Glass.shadowRadius, y: Theme.Glass.shadowOffset)
        }
    }
}
