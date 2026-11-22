import Foundation
import SwiftUI

/// The privacy policy, read from the same file that's published, so the copy in the app can't drift from it.
struct PrivacyPolicy {
    struct Section: Hashable {
        /// Empty for the lines before the first heading.
        var heading: String
        var body: String
    }

    var sections: [Section]

    static func load(from bundle: Bundle = .main) -> PrivacyPolicy? {
        guard let url = bundle.url(forResource: "privacy-policy", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        return PrivacyPolicy(markdown: text)
    }

    /// Reads `## ` headings and the paragraphs under them. The `# ` title is left out, since the screen has its own.
    init(markdown: String) {
        var sections: [Section] = []
        var heading = ""
        var lines: [String] = []
        func finish() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !heading.isEmpty || !body.isEmpty { sections.append(Section(heading: heading, body: body)) }
            lines = []
        }
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("## ") {
                finish()
                heading = String(line.dropFirst(3))
            } else if !line.hasPrefix("# ") {
                // A list item reads better as a bullet than as the dash it's written with.
                lines.append(line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line)
            }
        }
        finish()
        self.sections = sections
    }
}

struct PrivacyPolicyView: View {
    private let policy = PrivacyPolicy.load()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(policy?.sections ?? [], id: \.self) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        if !section.heading.isEmpty {
                            Text(section.heading)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Text(Self.styled(section.body))
                    }
                }
            }
            .padding()
            .frame(maxWidth: 640, alignment: .leading)
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Bold and links, keeping the line breaks between list items.
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
