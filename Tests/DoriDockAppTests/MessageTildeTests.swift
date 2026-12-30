import AppKit
@testable import DoriDockApp
import DoriDockCore
import Testing

@MainActor
struct MessageTildeTests {
    private func build(_ text: String, source: InputSource = .text) -> NSAttributedString {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let message = DockMessage(id: "tilde", threadId: "cost", role: .dori, text: text, source: source,
                                  createdAt: .now)
        let style = MessageText.Style(font: .systemFont(ofSize: 13), color: .labelColor, linkColor: .linkColor)
        return MessageText.build(message, style: style, home: home.path)
    }

    private func strikethroughs(in text: NSAttributedString) -> Int {
        var count = 0
        text.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value != nil { count += 1 }
        }
        return count
    }

    /// The attributes of all of the first occurrence of `part`, which must be one run.
    private func attributes(of part: String, in text: NSAttributedString) throws -> [NSAttributedString.Key: Any] {
        let range = (text.string as NSString).range(of: part)
        try #require(range.location != NSNotFound, "\(part) is missing from \(text.string)")
        var run = NSRange()
        let attributes = text.attributes(at: range.location, longestEffectiveRange: &run, in: range)
        #expect(run == range)
        return attributes
    }

    @Test(arguments: [
        "\u{D68C}\u{C758}\u{B294} 3~4\u{C2DC}, \u{B9C8}\u{AC10}\u{C740} 5~6\u{C77C}",
        "10~20\u{BD84} \u{AC78}\u{B824}\u{C694}~ \u{ADF8}\u{B9AC}\u{ACE0} 30~40\u{BD84}",
        "~~double~~ and ~single~",
        "Saved to ~/path/notes.md",
    ], [InputSource.text, .slack])
    func tildesStayLiteral(text: String, source: InputSource) {
        let result = build(text, source: source)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
    }

    @Test func tildesInsideStyledTextKeepTheStyle() throws {
        let result = build("`~/path` and **3~4** and *a~b*")
        #expect(result.string == "~/path and 3~4 and a~b")
        #expect(strikethroughs(in: result) == 0)
        let code = try #require(attributes(of: "~/path", in: result)[.font] as? NSFont)
        #expect(code.fontDescriptor.symbolicTraits.contains(.monoSpace))
        let bold = try #require(attributes(of: "3~4", in: result)[.font] as? NSFont)
        #expect(bold.fontDescriptor.symbolicTraits.contains(.bold))
    }

    @Test func tildesInLinksReachTheURL() throws {
        let result = build("[docs](https://example.com/~user) and <https://example.com/~raw>")
        #expect(result.string == "docs and https://example.com/~raw")
        let docs = try attributes(of: "docs", in: result)[.link] as? URL
        #expect(docs == URL(string: "https://example.com/~user"))
        let raw = try attributes(of: "https://example.com/~raw", in: result)[.link] as? URL
        #expect(raw == URL(string: "https://example.com/~raw"))
    }

    @Test func privateUseTextIsNotTakenForATilde() {
        let text = "a\u{E000}b 3~4 5~6"
        let result = build(text)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
    }
}
