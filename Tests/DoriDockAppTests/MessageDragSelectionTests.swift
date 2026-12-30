import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct MessageDragSelectionTests {
    @Test func plainTextDragSelectsSubstring() throws {
        let history = DragHistory(["Alpha Bravo"])
        defer { history.close() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + 1, y: rect.midY), CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test func firstPanelDragSelectsText() throws {
        let history = DragHistory(["Alpha Bravo"], panel: true)
        defer { history.close() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + 1, y: rect.midY), CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
        #expect(history.window.isKeyWindow)
    }

    @Test func fileReplySelectsAcrossWords() throws {
        let history = DragHistory(["Alpha Bravo Charlie <\(#filePath)>"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha Bravo")
    }

    @Test func longReplySelectsAcrossParagraphs() throws {
        let filler = String(repeating: "\u{D55C}", count: 260)
        let history = DragHistory(["Alpha\nBravo\n\(filler)"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha\nBravo")
    }

    @Test(arguments: [false, true], [-6, 1])
    func dragFromBubbleEdgeSelectsText(panel: Bool, inset: Int) throws {
        let history = DragHistory((0..<8).map { "Earlier \($0)" } + ["Alpha Bravo", "Later"], panel: panel)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + CGFloat(inset), y: rect.midY),
                                 CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test(arguments: ["\n", "\n\n"])
    func dragFromBetweenLinesSelectsText(separator: String) throws {
        let history = DragHistory(["Alpha\(separator)Bravo"])
        defer { history.close() }
        let block = try history.block("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: block.minX + 3, y: block.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == (separator == "\n" ? "Bravo" : "\nBravo"))
    }

    @Test(arguments: [false, true])
    func dragFromRowGapSelectsNextMessage(panel: Bool) throws {
        let history = DragHistory((0..<8).map { "Earlier \($0)" } + ["Above", "Alpha Bravo", "Later"], panel: panel)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let above = try history.block("Above")
        let rect = try history.rect("Alpha")
        // Below the bubble of the message above by half the row spacing.
        #expect(try history.drag(CGPoint(x: rect.minX + 1, y: above.minY - 8 - (panel ? 5 : 7)),
                                 CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test func dragFromBlankParagraphSelectsNextLine() throws {
        let filler = String(repeating: "\u{D55C}", count: 260)
        let history = DragHistory(["Alpha\n\nBravo\n\(filler)"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: (first.minY + last.maxY) / 2),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "\nBravo")
    }

    @Test func dragSelectsAcrossThreeMessages() throws {
        let history = DragHistory(["Alpha", "Bravo", "Charlie"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Charlie")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha\nBravo\nCharlie")
    }

    @Test(arguments: [1, 14, 15])
    func selectionSurvivesRefreshAndAppend(count: Int) async throws {
        let texts = (1..<count).map { "Earlier \($0)" } + ["Alpha"]
        let history = DragHistory(texts)
        defer { history.close() }
        await history.settleLanding()
        let rect = try history.rect("Alpha")
        let selected = try history.drag(CGPoint(x: rect.minX + 1, y: rect.midY), CGPoint(x: rect.maxX - 1, y: rect.midY))
        try #require(selected == "Alpha")
        history.update(texts)
        await history.settleLanding()
        #expect(history.selection == "Alpha")
        history.update(texts + ["Later"])
        await history.settleLanding()
        _ = try history.rect("Later")
        _ = try history.rect("Alpha")
        #expect(history.selection == "Alpha")
    }

    @Test func clickOnFileTokenOpensFileAndDragOverItSelects() throws {
        let history = DragHistory(["Open <\(#filePath)> now"])
        defer { history.close() }
        #expect(try history.click("[file1]") == "")
        #expect(history.openedFiles.map(\.path) == [#filePath])
        history.openedFiles.removeAll()
        let first = try history.rect("Open")
        let token = try history.rect("[file1]")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: token.maxX - 1, y: token.midY)) == "Open [file1]")
    }

    @Test func clickOnLinkOpensURL() throws {
        let history = DragHistory(["See [docs](https://example.com/docs) now"])
        defer { history.close() }
        #expect(try history.click("docs") == "")
        #expect(history.opened == [try #require(URL(string: "https://example.com/docs"))])
        history.opened.removeAll()
    }
}
