import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

/// AppKit's event thread stops the main run loop whenever the window server sends an event. Under Swift's async
/// main the stopped run may be the outermost one, which keeps the process alive: it then exits with status 0 in the
/// middle of a test run. A run entered from the outermost one and never left takes those stops instead; the main
/// actor's jobs, and the test runner's exit when it is done, go on inside it.
@MainActor
private func keepMainRunLoopRunning() {
    // Runs entered from now on. The outermost run was entered before, so it counts as none.
    var depth = 0
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.entry, .exit]).rawValue, true, 0) { _, activity in
        depth += activity == .entry ? 1 : -1
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    func enter() {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            // A run inside a test took the block; that test must not block here, so wait for the outermost run.
            guard depth == 0 else { return enter() }
            RunLoop.main.add(Port(), forMode: .default)
            while true { _ = CFRunLoopRunInMode(.defaultMode, .greatestFiniteMagnitude, false) }
        }
    }
    enter()
}

/// Hosts a conversation in an offscreen window and drives it with mouse events posted to the AppKit queue.
@MainActor
final class DragHistory {
    private final class MainWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    // Keep AppKit alive between cases when the last test window orders out.
    static let sentinel: NSWindow = {
        _ = NSApplication.shared
        keepMainRunLoopRunning()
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

    let role: MessageRole
    let source: InputSource

    init(_ texts: [String], panel: Bool = false, role: MessageRole = .dori, source: InputSource = .text) {
        self.role = role
        self.source = source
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
            DockMessage(id: "drag-\(index)", threadId: "drag", role: role, text: text,
                        source: source, createdAt: Date(timeIntervalSinceReferenceDate: Double(index)))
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

    func selection(of messageId: String) -> HistorySelection? {
        views.first { $0.messageId == messageId }?.selection
    }

    func selectedRange(of messageId: String) -> NSRange? {
        views.first { $0.messageId == messageId }?.selectedRange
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
        // The posted events carry no window and a screen location. The queue turns a posted event with a window
        // into window coordinates through the window server's frame for it, which can lag behind AppKit's and is
        // missing altogether outside a login session; a screen location involves no window server at all.
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ index: Int, posted: Bool = true) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: posted ? window.convertPoint(toScreen: point) : point,
                                            modifierFlags: [], timestamp: time + Double(index) / 1000,
                                            windowNumber: posted ? 0 : window.windowNumber, context: nil,
                                            eventNumber: number + index, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        let down = try event(.leftMouseDown, start, 0, posted: false)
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
