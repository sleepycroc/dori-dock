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
        "www.~x",
    ], [InputSource.text, .slack])
    func tildesStayLiteral(text: String, source: InputSource) {
        let result = build(text, source: source)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
    }

    private func traits(of part: String, in text: NSAttributedString) throws -> NSFontDescriptor.SymbolicTraits {
        let font = try #require(try attributes(of: part, in: text)[.font] as? NSFont)
        return font.fontDescriptor.symbolicTraits
    }

    @Test func tildesInsideStyledTextKeepTheStyle() throws {
        let result = build("`~/path` and **3~4** and *a~b*")
        #expect(result.string == "~/path and 3~4 and a~b")
        #expect(strikethroughs(in: result) == 0)
        #expect(try traits(of: "~/path", in: result).contains(.monoSpace))
        #expect(try traits(of: "3~4", in: result).contains(.bold))
        #expect(try traits(of: "a~b", in: result).contains(.italic))
    }

    @Test func tildesNextToEmphasisKeepTheStyle() throws {
        let result = build("_word_~ and ~**(bold)**")
        #expect(result.string == "word~ and ~(bold)")
        #expect(strikethroughs(in: result) == 0)
        #expect(try traits(of: "word", in: result).contains(.italic))
        #expect(try traits(of: "(bold)", in: result).contains(.bold))
    }

    @Test func aTildeBeforeAClosingMarkKeepsTheStyle() throws {
        let result = build("**\u{C548}\u{B155}~**\u{D558}\u{C138}\u{C694}")
        #expect(result.string == "\u{C548}\u{B155}~\u{D558}\u{C138}\u{C694}")
        #expect(try traits(of: "\u{C548}\u{B155}~", in: result).contains(.bold))
        #expect(try !traits(of: "\u{D558}\u{C138}\u{C694}", in: result).contains(.bold))
    }

    @Test(arguments: [
        ("~a~~b~", "~a~~b~"),
        ("~**a**b~", "~ab~"),
        ("x\r\n~a~ y", "x\n~a~ y"),
        ("~a ~b~ c~ d", "~a ~b~ c~ d"),
        ("[a ~b~ &amp; c](https://e.com/~u \"~t\")~d~", "a ~b~ & c~d~"),
        ("a@e.com ~a~ b", "a@e.com ~a~ b"),
        ("[docs]: https://e.com/~u\n[~docs~][docs] ~a~", "~docs~ ~a~"),
    ])
    func everyStrikethroughDelimiterStays(text: String, shown: String) {
        let result = build(text)
        #expect(result.string == shown)
        #expect(strikethroughs(in: result) == 0)
    }

    @Test(arguments: [InputSource.text, .slack])
    func nullCharactersBeforeALinkKeepTheTextAfterThem(source: InputSource) {
        let result = build("~y~&amp;~\\\0(\0[~a~](https://e.com/~u)\u{FE0F}", source: source)
        #expect(result.string == "~y~&~\\\u{FFFD}(\u{FFFD}~a~\u{FE0F}")
        #expect(strikethroughs(in: result) == 0)
    }

    @Test(arguments: [InputSource.text, .slack])
    func tildesAfterALinkDefinitionOverTwoLinesStay(source: InputSource) {
        let text = "\u{D68C}\u{C758}\u{B294} 3~4\u{C2DC}, \u{B9C8}\u{AC10}\u{C740} 5~6\u{C77C}"
        let result = build("[doc]:\n https://e.com\n" + text, source: source)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
    }

    @Test(arguments: [InputSource.text, .slack])
    func tildeEntitiesInALinkTitleStayNextToDroppedTildes(source: InputSource) throws {
        let result = build("[~a~&#126; ~d~](https://example.com)", source: source)
        #expect(result.string == "~a~~ ~d~")
        #expect(strikethroughs(in: result) == 0)
        #expect(try attributes(of: result.string, in: result)[.link] as? URL == URL(string: "https://example.com"))
    }

    @Test func tildesAroundALinkTitleKeepTheLink() throws {
        let result = build("[~a~](https://e.com)")
        #expect(result.string == "~a~")
        #expect(strikethroughs(in: result) == 0)
        #expect(try attributes(of: "a", in: result)[.link] as? URL == URL(string: "https://e.com"))
    }

    @Test func tildesInLinksReachTheURL() throws {
        let result = build("[docs](https://example.com/~user) and <https://example.com/~raw>")
        #expect(result.string == "docs and https://example.com/~raw")
        let docs = try attributes(of: "docs", in: result)[.link] as? URL
        #expect(docs == URL(string: "https://example.com/~user"))
        let raw = try attributes(of: "https://example.com/~raw", in: result)[.link] as? URL
        #expect(raw == URL(string: "https://example.com/~raw"))
    }

    @Test(arguments: [
        ("https://example.com/~raw~ 3~4~5", "https://example.com/~raw"),
        ("(www.example.com/~raw) 3~4~5", "www.example.com/~raw"),
    ])
    func tildesInBareLinksReachTheURL(text: String, link: String) throws {
        let result = build(text)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
        let url = try attributes(of: link, in: result)[.link] as? URL
        #expect(url?.absoluteString.hasSuffix("example.com/~raw") == true)
    }

    @Test(arguments: [
        "<b title=\"~x\">3~4</b>",
        "<!-- ~ --> 5~6",
        "<? ~ ?> 5~6",
        "<!X ~ > 5~6",
        "<![CDATA[ ~ ]]> 5~6",
    ])
    func tildesInInlineHTMLStay(text: String) {
        let result = build(text)
        #expect(result.string == text)
        #expect(strikethroughs(in: result) == 0)
    }

    @Test(arguments: [
        ("<a~b@example.com>", "a~b@example.com", "a~b@example.com", "mailto:a~b@example.com"),
        ("](https://e.com/~x", "](https://e.com/~x", "https://e.com/~x", "https://e.com/~x"),
    ])
    func tildesInEmailAddressesAndAfterStrayBracketsReachTheURL(text: String, shown: String, link: String,
                                                                url: String) throws {
        let result = build(text)
        #expect(result.string == shown)
        #expect((try attributes(of: link, in: result)[.link] as? URL)?.absoluteString == url)
    }

    @Test func tildesInABareAddressInsideBracketsStay() throws {
        let result = build("[https://example.com/~a~b](https://example.com/~a)")
        #expect(result.string == "https://example.com/~a~b")
        #expect(try attributes(of: result.string, in: result)[.link] as? URL == URL(string: "https://example.com/~a"))
    }

    @Test func privateUseCharactersNextToTildesStay() throws {
        let link = build("~ [docs](https://example.com/%EE%80%80)")
        #expect(try attributes(of: "docs", in: link)[.link] as? URL == URL(string: "https://example.com/%EE%80%80"))
        #expect(build("~&#xE000;").string == "~\u{E000}")
    }

    @Test(arguments: [
        ("\\~ stays and \\\\~a~", "~ stays and \\~a~"),
        ("``a ~ `b` c~`` and `unclosed ~", "a ~ `b` c~ and `unclosed ~"),
    ])
    func escapesAndCodeSpansShowNoExtraBackslash(text: String, shown: String) {
        let result = build(text)
        #expect(result.string == shown)
        #expect(strikethroughs(in: result) == 0)
    }
}
