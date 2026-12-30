import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct MessageDragSelectionTests {
    private final class MainWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    @MainActor
    private final class History {
        // Keep AppKit alive between cases when the last test window orders out.
        static let sentinel: NSWindow = {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 1, height: 1),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            return window
        }()
        let window: NSWindow
        let host: NSHostingView<AnyView>
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        lazy var model = AppModel(paths: paths, runsPeriodicSync: false)
        let speaker = ReplySpeaker()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        var opened: [URL] = []
        var openedFiles: [URL] = []

        init(_ texts: [String], panel: Bool = false) {
            _ = Self.sentinel
            let frame = CGRect(x: -30000, y: -30000, width: panel ? 380 : 720, height: 393)
            if panel {
                // The settings of the floating panel in PanelController.
                let floating = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
                floating.level = .floating
                floating.hidesOnDeactivate = false
                floating.isMovableByWindowBackground = true
                floating.isOpaque = false
                floating.backgroundColor = .clear
                floating.becomesKeyOnlyIfNeeded = true
                window = floating
            } else {
                window = MainWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            }
            window.animationBehavior = .none
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: AnyView(EmptyView()))
            host.sizingOptions = []
            window.contentView = host
            precondition(!NSScreen.screens.contains { $0.frame.intersects(window.frame) })
            window.orderFrontRegardless()
            if !panel { window.makeKey() }
            update(texts)
        }

        func close() {
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.orderOut(nil)
            #expect(opened.isEmpty)
            #expect(openedFiles.isEmpty)
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: paths.root)
            RunLoop.main.run(mode: .default, before: Date())
        }

        func update(_ texts: [String]) {
            let messages = texts.enumerated().map { index, text in
                DockMessage(id: "drag-\(index)", threadId: "drag", role: .dori, text: text,
                            source: .text, createdAt: Date(timeIntervalSinceReferenceDate: Double(index)))
            }
            let profile = DoriProfile(id: "test", name: "Test", workingDirectory: ".")
            host.rootView = AnyView(ConversationView(profile: profile, messages: messages, compact: window is Panel,
                                                      openURL: { [weak self] in self?.opened.append($0) },
                                                      openFile: { [weak self] in self?.openedFiles.append($0) },
                                                      pasteboard: pasteboard)
                .environment(model).environment(speaker))
            for _ in 0..<6 { layout() }
        }

        private func layout() {
            host.layoutSubtreeIfNeeded()
            window.display()
            CATransaction.flush()
            RunLoop.main.run(mode: .default, before: .distantPast)
        }

        func settleLanding() async {
            for _ in 0..<12 {
                await Task.yield()
                layout()
            }
        }

        private var views: [MessageTextNSView] {
            func find(_ view: NSView) -> [MessageTextNSView] {
                (view as? MessageTextNSView).map { [$0] } ?? view.subviews.flatMap(find)
            }
            return find(host)
        }

        private func view(showing text: String) throws -> MessageTextNSView {
            try #require(views.first { $0.window != nil && $0.string.contains(text) })
        }

        /// Where `text` is drawn, in window coordinates.
        func rect(_ text: String) throws -> CGRect {
            let view = try view(showing: text)
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: (view.string as NSString).range(of: text),
                                                       actualCharacterRange: nil)
            let rect = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            try #require(view.visibleRect.contains(CGPoint(x: rect.midX, y: rect.midY)))
            return view.convert(rect, to: nil)
        }

        /// The text area of the message that shows `text`, inside its bubble padding, in window coordinates.
        func block(_ text: String) throws -> CGRect {
            let view = try view(showing: text)
            let inset = view.textContainerInset
            return view.convert(view.bounds.insetBy(dx: inset.width, dy: inset.height), to: nil)
        }

        /// The selected text, which a copy through the first responder must put on the pasteboard as well.
        var selection: String {
            guard let selected = views.first?.selection?.selectedText else { return "" }
            pasteboard.clearContents()
            _ = window.firstResponder?.tryToPerform(#selector(NSText.copy(_:)), with: nil)
            #expect((pasteboard.string(forType: .string) ?? "") == selected)
            return selected
        }

        func drag(_ start: CGPoint, _ end: CGPoint) throws -> String {
            let hit = try #require(host.hitTest(host.superview?.convert(start, from: nil) ?? start))
            let scroll = try #require(hit.enclosingScrollView)
            let origin = window.frame.origin
            let offset = scroll.documentVisibleRect.origin
            let key = window.isKeyWindow
            let number = window.windowNumber * 10
            let time = ProcessInfo.processInfo.systemUptime
            func event(_ type: NSEvent.EventType, _ point: CGPoint, _ index: Int) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                timestamp: time + Double(index) / 1000,
                                                windowNumber: window.windowNumber, context: nil,
                                                eventNumber: number + index, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            }
            let down = try event(.leftMouseDown, start, 0)
            var tail = try (1...4).map { step in
                let fraction = CGFloat(step) / 4
                return try event(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * fraction,
                                                           y: start.y + (end.y - start.y) * fraction), step)
            }
            tail.append(try event(.leftMouseUp, end, 5))
            // The tracking view takes the posted events from the application queue inside mouseDown; anything a
            // responder leaves there goes through the window afterwards. Keep AppKit tracking in its own run-loop
            // turn, not the Swift Testing runner's outer loop.
            let events = tail
            // The queue converts a posted event to the window through the window server's frame, which can lag
            // behind AppKit's for a new window. Asking the server for it waits until it is current, and shows that
            // the window is off screen there too.
            let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
                as? [[String: Any]])?.first
            let bounds = try #require((info?[kCGWindowBounds as String] as? NSDictionary)
                .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) })
            #expect(bounds.minX == window.frame.minX && bounds.size == window.frame.size)
            let dispatch: @MainActor () -> Void = { [window] in
                for event in events.reversed() { NSApp.postEvent(event, atStart: true) }
                window.sendEvent(down)
                while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantPast,
                                                 inMode: .eventTracking, dequeue: true) {
                    window.sendEvent(next)
                    if next.type == .leftMouseUp { break }
                }
            }
            var delivered = false
            let deliver: @MainActor () -> Void = {
                dispatch()
                delivered = true
            }
            RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { deliver() } }
            RunLoop.main.run(mode: .default, before: Date())
            try #require(delivered)
            let text = selection
            print("drag \(start) -> \(end) hit=\(type(of: hit)) key=\(key)->\(window.isKeyWindow) selected=\(text.debugDescription)",
                  "origin=\(origin)->\(window.frame.origin) scroll=\(offset)->\(scroll.documentVisibleRect.origin)")
            #expect(window.frame.origin == origin)
            #expect(scroll.documentVisibleRect.origin == offset)
            return text
        }

        func click(_ text: String) throws -> String {
            let rect = try rect(text)
            return try drag(CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: rect.midX, y: rect.midY))
        }
    }

    @Test func plainTextDragSelectsSubstring() throws {
        let history = History(["Alpha Bravo"])
        defer { history.close() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + 1, y: rect.midY), CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test func firstPanelDragSelectsText() throws {
        let history = History(["Alpha Bravo"], panel: true)
        defer { history.close() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + 1, y: rect.midY), CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
        #expect(history.window.isKeyWindow)
    }

    @Test func fileReplySelectsAcrossWords() throws {
        let history = History(["Alpha Bravo Charlie <\(#filePath)>"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha Bravo")
    }

    @Test func longReplySelectsAcrossParagraphs() throws {
        let filler = String(repeating: "\u{D55C}", count: 260)
        let history = History(["Alpha\nBravo\n\(filler)"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha\nBravo")
    }

    @Test(arguments: [false, true], [-6, 1])
    func dragFromBubbleEdgeSelectsText(panel: Bool, inset: Int) throws {
        let history = History((0..<8).map { "Earlier \($0)" } + ["Alpha Bravo", "Later"], panel: panel)
        defer { history.close() }
        if panel { history.window.makeKey() }
        let rect = try history.rect("Alpha")
        #expect(try history.drag(CGPoint(x: rect.minX + CGFloat(inset), y: rect.midY),
                                 CGPoint(x: rect.maxX - 1, y: rect.midY)) == "Alpha")
    }

    @Test(arguments: ["\n", "\n\n"])
    func dragFromBetweenLinesSelectsText(separator: String) throws {
        let history = History(["Alpha\(separator)Bravo"])
        defer { history.close() }
        let block = try history.block("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: block.minX + 3, y: block.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == (separator == "\n" ? "Bravo" : "\nBravo"))
    }

    @Test(arguments: [false, true])
    func dragFromRowGapSelectsNextMessage(panel: Bool) throws {
        let history = History((0..<8).map { "Earlier \($0)" } + ["Above", "Alpha Bravo", "Later"], panel: panel)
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
        let history = History(["Alpha\n\nBravo\n\(filler)"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Bravo")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: (first.minY + last.maxY) / 2),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "\nBravo")
    }

    @Test func dragSelectsAcrossThreeMessages() throws {
        let history = History(["Alpha", "Bravo", "Charlie"])
        defer { history.close() }
        let first = try history.rect("Alpha")
        let last = try history.rect("Charlie")
        #expect(try history.drag(CGPoint(x: first.minX + 1, y: first.midY),
                                 CGPoint(x: last.maxX - 1, y: last.midY)) == "Alpha\nBravo\nCharlie")
    }

    @Test(arguments: [1, 14, 15])
    func selectionSurvivesRefreshAndAppend(count: Int) async throws {
        let texts = (1..<count).map { "Earlier \($0)" } + ["Alpha"]
        let history = History(texts)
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
        let history = History(["Open <\(#filePath)> now"])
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
        let history = History(["See [docs](https://example.com/docs) now"])
        defer { history.close() }
        #expect(try history.click("docs") == "")
        #expect(history.opened == [try #require(URL(string: "https://example.com/docs"))])
        history.opened.removeAll()
    }
}
