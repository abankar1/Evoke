import Foundation

public struct ChecklistItem: Hashable, Sendable {
    public var text: String
    public var isChecked: Bool

    public init(text: String, isChecked: Bool) {
        self.text = text
        self.isChecked = isChecked
    }
}

public struct ChecklistProgress: Hashable, Sendable {
    public var done: Int
    public var total: Int
}

/// Notes are plain text, and a line like `- [ ] Milk` is a checklist item, so they survive backups, sharing and
/// any text editor unchanged.
public enum NotesChecklist {
    public enum Line: Hashable, Sendable {
        case item(ChecklistItem)
        case text(String)
    }

    private static let bullets = ["- ", "* ", "+ ", "• "]

    public static func lines(_ notes: String) -> [Line] {
        notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(parse)
    }

    public static func items(_ notes: String) -> [ChecklistItem] {
        lines(notes).compactMap { line -> ChecklistItem? in
            if case .item(let item) = line { return item }
            return nil
        }
    }

    /// True when the notes have items and nothing else but blank lines.
    public static func isChecklist(_ notes: String) -> Bool {
        var hasItem = false
        for line in lines(notes) {
            switch line {
            case .item:
                hasItem = true
            case .text(let text):
                if !text.allSatisfy(\.isWhitespace) { return false }
            }
        }
        return hasItem
    }

    /// Turns every non-blank line into an item, keeping existing items and their ticks.
    public static func makeChecklist(_ notes: String) -> String {
        lines(notes).map { line -> String in
            guard case .text(let text) = line else { return render(line) }
            var rest = Substring(text.trimmingCharacters(in: .whitespaces))
            guard !rest.isEmpty else { return "" }
            if let bullet = bullets.first(where: { rest.hasPrefix($0) }) { rest = rest.dropFirst(bullet.count) }
            return render(.item(ChecklistItem(text: String(rest), isChecked: false)))
        }.joined(separator: "\n")
    }

    /// Strips the markers, leaving plain lines.
    public static func makePlain(_ notes: String) -> String {
        lines(notes).map { line -> String in
            switch line {
            case .item(let item): item.text
            case .text(let text): text
            }
        }.joined(separator: "\n")
    }

    /// Flips the `index`-th item (counting items only). Only its box changes; line endings are normalized to `\n`.
    public static func toggleItem(at index: Int, in notes: String) -> String {
        updatingItem(at: index, in: notes) { !$0 }
    }

    /// Ticks or unticks the `index`-th item (counting items only). Only its box changes; line endings are
    /// normalized to `\n`.
    public static func setItem(at index: Int, isChecked: Bool, in notes: String) -> String {
        updatingItem(at: index, in: notes) { _ in isChecked }
    }

    /// Every item unticked, ready for a repeating reminder's next time. Notes with nothing ticked come back exactly
    /// as they were.
    public static func unticked(_ notes: String) -> String {
        var result = notes
        for (index, item) in items(notes).enumerated() where item.isChecked {
            result = setItem(at: index, isChecked: false, in: result)
        }
        return result
    }

    /// Gives the `index`-th item the tick `change` picks. Every other line is kept exactly as written, so ticking
    /// one item never loses the indentation or bullets of the rest.
    private static func updatingItem(at index: Int, in notes: String, _ change: (Bool) -> Bool) -> String {
        var itemIndex = -1
        return notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line -> String in
            guard case .item(let item) = parse(line) else { return String(line) }
            itemIndex += 1
            let isChecked = change(item.isChecked)
            guard itemIndex == index, isChecked != item.isChecked else { return String(line) }
            // Find the box the same way `parse` does, and swap only the mark inside it.
            var rest = line.drop(while: { $0 == " " || $0 == "\t" })
            if let bullet = bullets.first(where: { rest.hasPrefix($0) }) { rest = rest.dropFirst(bullet.count) }
            let mark = rest.index(after: rest.startIndex)
            return line[..<mark] + (isChecked ? "x" : " ") + line[line.index(after: mark)...]
        }.joined(separator: "\n")
    }

    /// Notes that hold exactly these items.
    public static func notes(from items: [ChecklistItem]) -> String {
        items.map { render(.item($0)) }.joined(separator: "\n")
    }

    public static func progress(_ notes: String) -> ChecklistProgress {
        let items = items(notes)
        return ChecklistProgress(done: items.filter(\.isChecked).count, total: items.count)
    }

    /// The first line with any text, without its checklist marker. For alert bodies and list rows.
    public static func preview(_ notes: String) -> String? {
        for line in lines(notes) {
            let text = switch line {
            case .item(let item): item.text
            case .text(let plain): plain
            }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// The notes with items drawn as ☐ and ☑, for sharing outside the app.
    public static func shareText(_ notes: String) -> String {
        lines(notes).map { line -> String in
            switch line {
            case .item(let item): "\(item.isChecked ? "☑" : "☐") \(item.text)"
            case .text(let text): text
            }
        }.joined(separator: "\n")
    }

    private static func parse(_ line: Substring) -> Line {
        var rest = line.drop(while: { $0 == " " || $0 == "\t" })
        if let bullet = bullets.first(where: { rest.hasPrefix($0) }) { rest = rest.dropFirst(bullet.count) }
        let box = Array(rest.prefix(3))
        guard box.count == 3, box[0] == "[", box[2] == "]", [" ", "x", "X"].contains(box[1]) else {
            return .text(String(line))
        }
        let text = rest.dropFirst(3).drop(while: \.isWhitespace)
        return .item(ChecklistItem(text: String(text), isChecked: box[1] != " "))
    }

    private static func render(_ line: Line) -> String {
        switch line {
        case .item(let item): "- [\(item.isChecked ? "x" : " ")] \(item.text)"
        case .text(let text): text
        }
    }
}
