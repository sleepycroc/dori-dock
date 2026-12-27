import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

@MainActor
struct HistoryCostTests {
    private let line = String(repeating: "\u{D55C}\u{AE00} ", count: 16)

    private func reply(_ index: Int) -> DockMessage {
        DockMessage(id: "reply-\(index)", threadId: "cost", role: .dori,
                    text: String(repeating: line + "\n", count: 32), source: .text, createdAt: .now)
    }

    @Test func longRepliesDoNotAllLayOutOnOpen() {
        let replies = (0..<6).map(reply)
        let fits = EagerHistory.fits(replies)
        #expect(!fits)
        #expect(EagerHistory.fits([reply(0)]))
    }

    @Test func shortASCIIHistoryStillLaysOutWholeOnSwitch() {
        let messages = (0..<13).map { index in
            let text = String(repeating: "**Update** other-\(index) with details on the pending work.\n",
                              count: HistoryVisibilityTests.Shape.everyThird.lines(at: index, replyAt: 13))
            return DockMessage(id: "other-\(index)", threadId: "other", role: .owner,
                               text: text, source: .text, createdAt: .now)
        }
        #expect(EagerHistory.fits(messages))
    }

    @Test func longReplyLaysOutOneSelectableFieldPerParagraph() {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: MessageContent(message: reply(0)).textSelection(.enabled))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(fields)
        }
        let paragraphs = fields(host).filter { $0.isSelectable && $0.stringValue == line }
        #expect(paragraphs.count == 32)
    }
}
