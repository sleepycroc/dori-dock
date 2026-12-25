import AppKit
import DoriDockCore
import SwiftUI

extension ComposerNSTextView {
    func token(at event: NSEvent) -> ComposerPreview.Hit? {
        guard preview.hasTokens, let layoutManager, let textContainer, let textStorage else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let index = layoutManager.characterIndex(for: local, in: textContainer,
                                                 fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < textStorage.length,
              let token = textStorage.attribute(.attachment, at: index, effectiveRange: nil) as? ComposerAttachment
        else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: index, length: 1),
                                              actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        guard rect.contains(local) else { return nil }
        return ComposerPreview.Hit(token: token, rect: rect.offsetBy(dx: origin.x, dy: origin.y))
    }
}

@MainActor
final class ComposerPreview {
    struct Hit {
        let token: ComposerAttachment
        let rect: NSRect
    }

    var expand: ((ComposerAttachment) -> Void)?
    var hasTokens = false
    private let popover = NSPopover()
    private var current: ComposerAttachment?
    private var dismissal: Task<Void, Never>?

    func hover(_ hit: Hit?, in view: NSView) {
        guard let hit, hit.token.kind != .file else { return leave() }
        dismissal?.cancel()
        dismissal = nil
        guard current !== hit.token || !popover.isShown else { return }
        close()
        current = hit.token
        let token = hit.token
        let content = Button { [weak self] in
            self?.close()
            self?.expand?(token)
        } label: {
            MediaPreview(url: token.url, kind: token.kind, expanded: false)
                .frame(width: 320, height: 240)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Enlarge \(token.url.lastPathComponent)")
        .onHover { [weak self] inside in
            guard let self, self.current === token else { return }
            if inside {
                self.dismissal?.cancel()
                self.dismissal = nil
            } else {
                self.leave()
            }
        }
        popover.behavior = .semitransient
        popover.animates = false
        popover.contentViewController = NSHostingController(rootView: content)
        popover.show(relativeTo: hit.rect, of: view, preferredEdge: .maxY)
    }

    func leave() {
        guard current != nil, dismissal == nil else { return }
        // Leave enough time to cross the gap between the glyph and its popover.
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.close()
        }
    }

    func close() {
        dismissal?.cancel()
        dismissal = nil
        current = nil
        popover.close()
        popover.contentViewController = nil
    }
}
