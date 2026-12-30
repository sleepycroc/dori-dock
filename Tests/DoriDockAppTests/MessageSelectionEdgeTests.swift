import AppKit
@testable import DoriDockApp
import DoriDockCore
import Testing

@MainActor
@Suite(.serialized)
struct MessageSelectionEdgeTests {
    @Test(arguments: [false, true])
    func dragFromLaneCardPaddingSelectsText(panel: Bool) throws {
        let history = DragHistory(["Alpha Bravo"], panel: panel, role: .lane)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX - 5, y: rect.midY),
                                 CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test func dragEndingInsideAnEmojiTakesItWhole() throws {
        let history = DragHistory(["A\u{1F600}B"])
        defer { history.close() }
        let start = try history.rect("A")
        let emoji = try history.rect("\u{1F600}")
        #expect(try history.drag(CGPoint(x: start.minX + 1, y: start.midY),
                                 CGPoint(x: emoji.maxX - 2, y: emoji.midY)) == "A\u{1F600}")
        #expect(try history.drag(CGPoint(x: start.minX + 1, y: start.midY),
                                 CGPoint(x: emoji.minX + 2, y: emoji.midY)) == "A")
    }

    @Test(arguments: ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "e\u{301}"])
    func dragNeverSplitsAComposedCharacter(character: String) throws {
        let history = DragHistory(["A\(character)B"])
        defer { history.close() }
        let start = try history.rect("A")
        let composed = try history.rect(character)
        for fraction in stride(from: 0.1, through: 0.9, by: 0.2) {
            let end = CGPoint(x: composed.minX + composed.width * fraction, y: composed.midY)
            let selected = try history.drag(CGPoint(x: start.minX + 1, y: start.midY), end)
            #expect(["A", "A\(character)"].contains(selected), "\(fraction): \(selected.unicodeScalars.map(\.value))")
        }
    }

    @Test func selectionEndsInsideACharacterMoveToItsEdges() throws {
        let history = DragHistory(["A\u{1F600}B"])
        defer { history.close() }
        let selection = try #require(history.selection(of: "drag-0"))
        selection.select(from: .init(messageId: "drag-0", offset: 2), to: .init(messageId: "drag-0", offset: 4))
        #expect(selection.selectedText == "\u{1F600}B")
        #expect(history.selectedRange(of: "drag-0") == NSRange(location: 1, length: 3))
    }

    @Test(arguments: [false, true])
    func dragIntoAndFromABlankCRLFLineKeepsTheLineBreakWhole(panel: Bool) throws {
        let history = DragHistory(["Alpha\r\n\r\nBravo"], panel: panel, role: .requester, source: .slack)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        let blank = CGPoint(x: first.minX + 1, y: (first.minY + last.maxY) / 2)
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY), blank) == "Alpha\r\n")
        #expect(try history.drag(blank, CGPoint(x: last.maxX - 1, y: last.midY)) == "\r\nBravo")
    }

    @Test func rangesNeverEndInsideACRLF() {
        let text = "a\r\nb" as NSString
        for lower in 0...text.length {
            for upper in lower...text.length {
                let range = CharacterEdges(text as String).range(from: lower, to: upper)
                #expect(range.location != 2 && NSMaxRange(range) != 2, "\(lower)..<\(upper) gave \(range)")
            }
        }
    }

    @Test(arguments: [false, true])
    func dragOverSeparateCRAndLFStopsBeforeTheLF(panel: Bool) throws {
        let history = DragHistory(["Alpha\r\u{301}\nBravo"], panel: panel, role: .requester, source: .slack)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let first = try history.rect("Alpha")
        // The CR ends the first line; the mark and the LF make the second.
        let second = CGPoint(x: first.minX + 15, y: first.midY - first.height)
        // From the bubble's padding, as the review did: TextKit squeezes the first glyphs of this text together.
        #expect(try history.drag(CGPoint(x: first.minX - 5, y: first.midY), second) == "Alpha\r\u{301}")
        #expect(history.selectedRange(of: "drag-0") == NSRange(location: 0, length: 7))
    }

    // A cluster ends after CR or LF, so a mark between them stands alone (UAX #29, GB4 and GB5).
    @Test(arguments: [("a\r\u{301}\nb", [0, 1, 2, 3, 4, 5]), ("a\r\nb", [0, 1, 3, 4])])
    func rangesWidenToTheNearestCharacterEdges(text: String, edges: [Int]) {
        let string = text as NSString
        for index in 0..<string.length {
            let range = CharacterEdges(text).character(at: index)
            let start = edges.last { $0 <= index } ?? 0
            let end = edges.first { $0 > index } ?? string.length
            #expect(range == NSRange(location: start, length: end - start), "character at \(index)")
        }
        for lower in 0...string.length {
            for upper in lower...string.length {
                let start = edges.last { $0 <= lower } ?? 0
                let end = edges.first { $0 >= upper } ?? string.length
                #expect(CharacterEdges(text).range(from: lower, to: upper) == NSRange(location: start, length: end - start),
                        "\(lower)..<\(upper)")
            }
        }
    }

    @Test(arguments: [false, true])
    func dragAlongALineThatStartsWithAMarkKeepsThePreviousLineBreakOut(panel: Bool) throws {
        let history = DragHistory(["Alpha\r\n\u{301}Bravo"], panel: panel, role: .requester, source: .slack)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let first = try history.rect("Alpha")
        let second = first.midY - first.height
        #expect(try history.drag(CGPoint(x: first.minX - 5, y: second), CGPoint(x: first.maxX + 40, y: second))
            == "\u{301}Bravo")
        #expect(history.selectedRange(of: "drag-0") == NSRange(location: 7, length: 6))
    }

    @Test func rangesEndOnGraphemeClusterEdges() {
        let texts: [NSString] = ["Alpha\r\n\u{301}Bravo", "Alpha\r\u{301}\nBravo", "Alpha\r\n\r\nBravo", "a\r\nb", "\r\n",
                                 "A\u{1F600}B", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "e\u{301}",
                                 "\u{1F1F0}\u{1F1F7}", NSString(characters: [0x61, 0xD83D, 0x62], length: 3), ""]
        for text in texts {
            var edges = [0]
            for character in text as String { edges.append(edges[edges.count - 1] + character.utf16.count) }
            #expect(edges.last == text.length)
            let characters = CharacterEdges(text as String)
            for lower in 0...text.length {
                for upper in lower...text.length {
                    let range = characters.range(from: lower, to: upper)
                    #expect(edges.contains(range.location) && edges.contains(NSMaxRange(range))
                            && range.location <= lower && NSMaxRange(range) >= upper,
                            "\(Array((text as String).unicodeScalars).map(\.value)) \(lower)..<\(upper) gave \(range)")
                }
            }
        }
    }

    @Test func slackLinkToLocalFileIsNotClickable() throws {
        let history = DragHistory(["See [docs](file:///tmp/sample.txt) now"], source: .slack)
        defer { history.close() }
        #expect(try history.click("docs") == "")
        #expect(history.opened.isEmpty && history.openedFiles.isEmpty)
    }

    @Test func slackWebLinkStillOpens() throws {
        let history = DragHistory(["See [docs](https://example.com/docs) now"], source: .slack)
        defer { history.close() }
        #expect(try history.click("docs") == "")
        #expect(history.opened == [try #require(URL(string: "https://example.com/docs"))])
        history.opened.removeAll()
    }
}
