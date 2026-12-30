import AppKit
import DoriDockCore
import SwiftUI

extension ComposerNSTextView {
    func token(at event: NSEvent) -> TokenPreview<ComposerAttachment>.Hit? {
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
        return TokenPreview.Hit(token: token, rect: rect.offsetBy(dx: origin.x, dy: origin.y))
    }
}

/// A token in text that stands for a local file.
protocol MediaToken: AnyObject {
    var url: URL { get }
    var kind: AttachmentKind { get }
}

extension ComposerAttachment: MediaToken {}

/// Shows a preview of the image or video token under the pointer.
@MainActor
final class TokenPreview<Token: MediaToken> {
    struct Hit {
        let token: Token
        let rect: NSRect
    }

    var expand: ((Token) -> Void)?
    var hasTokens = false
    /// How long the pointer rests on a token before its preview opens.
    var delay = Duration.zero
    private let popover = NSPopover()
    private var current: Token?
    private var dismissal: Task<Void, Never>?
    private var pending: (token: Token, task: Task<Void, Never>)?

    func hover(_ hit: Hit?, in view: NSView) {
        guard let hit, hit.token.kind != .file else { return leave() }
        dismissal?.cancel()
        dismissal = nil
        guard current !== hit.token || !popover.isShown else { return }
        guard delay > .zero else { return show(hit, in: view) }
        guard pending?.token !== hit.token else { return }
        pending?.task.cancel()
        let delay = delay
        pending = (hit.token, Task { [weak self, weak view] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let view else { return }
            self.pending = nil
            self.show(hit, in: view)
        })
    }

    private func show(_ hit: Hit, in view: NSView) {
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
        pending?.task.cancel()
        pending = nil
        guard current != nil, dismissal == nil else { return }
        // Leave enough time to cross the gap between the glyph and its popover.
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.close()
        }
    }

    func close() {
        pending?.task.cancel()
        pending = nil
        dismissal?.cancel()
        dismissal = nil
        current = nil
        popover.close()
        popover.contentViewController = nil
    }
}
