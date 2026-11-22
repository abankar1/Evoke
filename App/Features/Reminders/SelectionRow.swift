import SwiftUI

/// A list row that shows a checkmark when it's the chosen one.
struct SelectionRow: View {
    let title: String
    let isSelected: Bool
    let isPlaying: Bool
    let action: () -> Void

    init(_ title: String, isSelected: Bool, isPlaying: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.isPlaying = isPlaying
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                if isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.Palette.accent)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
