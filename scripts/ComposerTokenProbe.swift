import AppKit
import DoriDockCore
import SwiftUI

// After swift build, compile from the repository root with the debug Core library:
// swiftc -swift-version 6 -I .build/debug -L .build/debug -lDoriDockCore -lsqlite3 \
//   Sources/DoriDockApp/Main/{ComposerAttachments,ComposerPasteboard,ComposerPreview,ComposerTextView,FileToken}.swift \
//   scripts/ComposerTokenProbe.swift -o "$TMPDIR/probe" && "$TMPDIR/probe"
@main
struct ComposerTokenProbe {
    @MainActor
    static func main() throws {
        let scroll = ComposerScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 80)
        let view = scroll.textView
        view.frame = scroll.bounds
        var draft = MessageDraft()
        let editor = ComposerTextView(draft: Binding(get: { draft }, set: { draft = $0 }),
                                      focused: .constant(false), editor: ComposerEditor(), maxLines: 4,
                                      enabled: true, onSubmit: {}, onAlternateSubmit: {},
                                      onError: { print($0) }, onExpand: { _ in })
        let coordinator = editor.makeCoordinator()
        view.delegate = coordinator
        guard let storage = view.textStorage, let layout = view.layoutManager,
              let container = view.textContainer else { return }
        func measure(_ name: String) {
            layout.ensureLayout(for: container)
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: 0, length: 1),
                                           actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            let label = NSAttributedString(string: "[image1]", attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            ])
            let advance = layout.location(forGlyphAt: 1).x - layout.location(forGlyphAt: 0).x
            let point = NSPoint(x: label.size().width - 4, y: rect.midY)
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(point, to: nil),
                                           modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                           eventNumber: 0, clickCount: 0, pressure: 0)
            let hit = event.flatMap { view.token(at: $0) } != nil
            print("\(name) label=\(label.size().width) advance=\(advance) rect=\(rect.width) hit@50=\(hit)")
        }
        view.string = "x"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertFiles([FileManager.default.temporaryDirectory.appendingPathComponent("probe.png")])
        measure("insert")
        coordinator.load(draft, into: view)
        measure("reload")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(Data([137, 80, 78, 71]), forType: .png)
        view.setSelectedRange(NSRange(location: 0, length: 1))
        _ = view.insertAttachments(from: board)
        measure("paste")
        let temporary = draft.attachments.first?.fileURL
        print("before clear: undo=\(view.undoManager?.canUndo == true)")
        draft.cancel()
        coordinator.load(draft, into: view)
        if let temporary {
            print("after clear: undo=\(view.undoManager?.canUndo == true) PNG exists=\(FileManager.default.fileExists(atPath: temporary.path))")
        }
        draft.text = String(repeating: "a", count: 3_000_000)
        coordinator.load(draft, into: view)
        let start = CFAbsoluteTimeGetCurrent()
        for index in 0..<100 {
            storage.replaceCharacters(in: NSRange(location: 2_999_999, length: 1), with: index.isMultiple(of: 2) ? "b" : "a")
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        }
        print(String(format: "3M, 100 edits: %.3f ms/edit", (CFAbsoluteTimeGetCurrent() - start) * 10))
    }
}
