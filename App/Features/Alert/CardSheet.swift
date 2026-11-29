import SwiftUI
import UIKit

extension View {
    /// How the pop-up and the done card are shown. On iPhone they come up half the screen high and can be drawn up.
    /// On iPad half the screen is the wrong size both ways: upright it leaves a band of nothing below them, and on its
    /// side it hides the last button. So there they're a card in the middle, as tall as what's in it.
    func cardSheet() -> some View {
        modifier(CardSheet())
    }
}

private struct CardSheet: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if #available(iOS 18.0, *) {
                content
                    .presentationSizing(.form.fitted(horizontal: false, vertical: true))
            } else {
                // A sheet can't size itself to fit before iOS 18, so it keeps the iPad's standard card.
                content
            }
        } else {
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}
