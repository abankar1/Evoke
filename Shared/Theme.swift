import SwiftUI

/// The app's look in one place: every colour, fill, corner and shadow comes from here, so nothing ends up a slightly
/// different shade from its neighbour. Screens use these names, never a colour or number of their own.
enum Theme {
    /// Colours with a meaning.
    enum Palette {
        /// Buttons, ticks, the filter and anything else you tap.
        static let accent = Color.accentColor
        /// Gone off and waiting: a due reminder, a timer that's finished.
        static let attention = Color.red
        /// Swipe to mark done.
        static let done = Color.green
        /// Swipe to reopen.
        static let reopen = Color.blue
        /// Move a day later.
        static let laterDay = Color.indigo
        /// Move an hour later.
        static let laterHour = Color.orange
        /// Timers on the Lock Screen and in the Dynamic Island, and the Shortcuts tile.
        static let timer = Color.orange
        /// The Super Size timer: light text on black, for reading across a room.
        static let stage = Color.black
        static let onStage = Color.white
        static let onStageSecondary = Color.white.opacity(0.7)
        /// Text on a coloured background, such as a category's icon.
        static let onColor = Color.white
    }

    /// Backgrounds behind small controls.
    enum Fill {
        /// Behind every chip and pill-shaped control: date and time, quick times, an unselected day.
        static let chip = Color(.tertiarySystemFill)
        /// A soft wash of the accent, such as the area a place reminder covers.
        static let accentWash = Color.accentColor.opacity(0.2)
    }

    /// Corners.
    enum Radius {
        /// Glass panels: tips, the quick reminder toolbar.
        static let panel: CGFloat = 24
    }

    /// The frosted glass that floats over the lists.
    enum Glass {
        static let material = Material.regularMaterial
        static let shadow = Color.black.opacity(0.12)
        static let shadowRadius: CGFloat = 14
        static let shadowOffset: CGFloat = 6
    }

    /// Chips: the date and time, the quick times and the like.
    enum Chip {
        /// The height of a chip, the same as the system's own date and time chips.
        static let height: CGFloat = 34
        static let horizontalPadding: CGFloat = 12
    }
}

extension View {
    /// A label drawn as a chip, for anything that should look like the date and time chips beside it.
    func themeChip(isActive: Bool = false) -> some View {
        foregroundStyle(isActive ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(.primary))
            .padding(.horizontal, Theme.Chip.horizontalPadding)
            .frame(minHeight: Theme.Chip.height)
            .background(Theme.Fill.chip, in: .capsule)
    }
}
