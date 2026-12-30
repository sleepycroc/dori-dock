import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

@MainActor
struct MessageTextStructureTests {
    private let line = String(repeating: "\u{D55C}\u{AE00} ", count: 16)
    private let body = String(repeating: "Build checked, run the tests to verify output. Now\n", count: 16)

    private var messages: [DockMessage] {
        [
            DockMessage(id: "reply", threadId: "cost", role: .dori,
                        text: String(repeating: line + "\n", count: 32), source: .text, createdAt: .now),
            DockMessage(id: "file", threadId: "cost", role: .dori,
                        text: "\u{D55C}\n\(body)File <\(#filePath)> here", source: .text, createdAt: .now),
        ]
    }

    private func textViews(in view: NSView) -> [MessageTextNSView] {
        (view as? MessageTextNSView).map { [$0] } ?? view.subviews.flatMap(textViews)
    }

    @Test func eachMessageIsOneTextViewAndASelectionSpansThem() throws {
        _ = NSApplication.shared
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let model = AppModel(paths: paths, runsPeriodicSync: false)
        let speaker = ReplySpeaker()
        let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 720, height: 1600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let profile = DoriProfile(id: "test", name: "Test", workingDirectory: ".")
        let messages = messages
        func render() -> AnyView {
            AnyView(ConversationView(profile: profile, messages: messages, openURL: { Issue.record("Opened \($0)") },
                                     pasteboard: NSPasteboard(name: NSPasteboard.Name(UUID().uuidString)))
                .environment(model).environment(speaker))
        }
        let host = NSHostingView(rootView: render())
        host.sizingOptions = []
        window.contentView = host
        defer {
            window.contentView = nil
            try? FileManager.default.removeItem(at: paths.root)
        }
        for _ in 0..<4 { host.layoutSubtreeIfNeeded() }

        let views = textViews(in: host)
        #expect(views.map(\.messageId).sorted() == ["file", "reply"])
        let reply = try #require(views.first { $0.messageId == "reply" })
        let file = try #require(views.first { $0.messageId == "file" })
        #expect(reply.string == messages[0].text)
        #expect(file.string == "\u{D55C}\n\(body)File [file1] here")
        #expect(Set(views.map { ObjectIdentifier($0.textStorage) }).count == 2)
        // SwiftUI sizes the bubble; the text drawn in it must fit.
        for view in views {
            let area = view.bounds.height - 2 * view.textContainerInset.height
            #expect(view.layoutManager.usedRect(for: view.textContainer).height <= area + 0.5, "\(view.messageId)")
        }

        let selection = try #require(reply.selection)
        selection.select(from: .init(messageId: "reply", offset: 10), to: .init(messageId: "file", offset: 5))
        let replyLength = reply.string.utf16.count
        #expect(reply.selectedRange == NSRange(location: 10, length: replyLength - 10))
        #expect(file.selectedRange == NSRange(location: 0, length: 5))
        #expect(selection.selectedText == (reply.string as NSString).substring(from: 10) + "\n"
            + (file.string as NSString).substring(to: 5))

        // One layout for the unconstrained width and one for the bubble width, and none again for the same text.
        let passes = views.map(\.text.layoutPasses)
        #expect(passes.allSatisfy { (1...3).contains($0) }, "Layout passes: \(passes)")
        host.rootView = render()
        for _ in 0..<4 { host.layoutSubtreeIfNeeded() }
        #expect(views.map(\.text.layoutPasses) == passes)
        #expect(textViews(in: host).map(ObjectIdentifier.init) == views.map(ObjectIdentifier.init))
    }
}
