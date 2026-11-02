import ReminderCore
import SwiftUI

enum CategoryStyle {
    static let defaultColor = "#FF9500"
    static let defaultSymbol = "tag.fill"

    private static let palette = [
        ("#FF3B30", "Red"), ("#FF9500", "Orange"), ("#FFCC00", "Yellow"), ("#34C759", "Green"), ("#00C7BE", "Mint"),
        ("#30B0C7", "Teal"), ("#007AFF", "Blue"), ("#5856D6", "Indigo"), ("#AF52DE", "Purple"), ("#FF2D55", "Pink"),
        ("#A2845E", "Brown"), ("#8E8E93", "Gray"),
    ]

    static let colors = palette.map(\.0)

    static func colorName(_ hex: String) -> String {
        palette.first { $0.0 == hex }?.1 ?? "Color"
    }

    static let symbols = [
        "tag.fill", "person.fill", "briefcase.fill", "house.fill", "cart.fill", "heart.fill", "cross.case.fill",
        "pills.fill", "dumbbell.fill", "fork.knife", "cup.and.saucer.fill", "book.fill", "graduationcap.fill",
        "car.fill", "airplane", "pawprint.fill", "leaf.fill", "gift.fill", "dollarsign.circle.fill", "phone.fill",
        "wrench.and.screwdriver.fill", "star.fill", "music.note", "gamecontroller.fill",
    ]
}

extension Color {
    /// From a "#RRGGBB" string. Anything else comes out gray.
    init(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = .gray
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}

extension CategorySpec {
    var color: Color { Color(hex: colorHex) }
}
