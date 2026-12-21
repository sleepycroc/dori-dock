import AppKit
import DoriDockCore
import SwiftUI

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
@Observable
final class PanelController {
    let model: AppModel
    private let window = FloatingPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false
    )
    private(set) var expanded = false
    private(set) var capture: PanelCapture?
    private(set) var speech: SpeechRecognizer?
    private(set) var error: String?
    private(set) var stopping = false

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        let host = NSHostingView(rootView: PanelView(controller: self))
        host.sizingOptions = []
        window.contentView = host
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            window.setFrame(NSRect(x: area.maxX - 300, y: area.maxY - 68, width: 280, height: 48), display: false)
        }
        let name = "DoriDockFloatingPanel"
        window.setFrameUsingName(name, force: true)
        window.setFrameAutosaveName(name)
        resize()
        window.orderFrontRegardless()
    }

    func togglePreview() {
        expanded.toggle()
        resize()
    }

    func openLatest() {
        guard let target = model.panelState.openTarget else { return }
        model.openThread(target.threadId, profileId: target.profileId)
        if expanded { togglePreview() }
    }

    private func resize() {
        let height: CGFloat = capture != nil ? 220 : (expanded ? 156 : 48)
        let size = NSSize(width: 280, height: height)
        var origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - size.height)
        if let area = (window.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
            origin.y = max(area.minY, min(origin.y, area.maxY - size.height))
        }
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    func toggleListening() {
        switch PanelCapture.hotkeyAction(for: speech?.session.state, stopping: stopping) {
        case .ignore:
            return
        case .cancelPendingStart:
            cancel()
            return
        case .stop:
            stopping = true
            speech?.stop()
            if speech?.session.state == .idle { cancel() }
            return
        case .start:
            stopping = false
            error = nil
        }
        guard let profile = model.selectedProfile else { return }
        capture = PanelCapture(profile: profile, panel: model.panelState, expanded: expanded)
        let recognizer = SpeechRecognizer(locale: Locale(identifier: model.settings.speechLocale))
        speech = recognizer
        resize()
        Task { [weak self] in
            guard self?.speech === recognizer else { return }
            await recognizer.start()
        }
    }

    func cancel() {
        speech?.cancel()
        speech = nil
        capture = nil
        stopping = false
        error = nil
        resize()
    }

    func speechChanged() {
        guard let speech else { return }
        switch speech.session.state {
        case .idle:
            cancel()
        case .captured:
            route(confirmed: false)
        default:
            break
        }
    }

    func send() {
        route(confirmed: true)
    }

    private func route(confirmed: Bool) {
        guard let speech, let capture, capture.profile == model.selectedProfile,
              let action = capture.action(for: speech.session.state, confirmed: confirmed) else { return }
        switch action {
        case .review:
            return
        case .noThread:
            error = "No thread to open."
            return
        case .open(let id):
            model.openThread(id, profileId: capture.profile.id)
        case .send(let text, let threadId):
            guard model.send(text: text, source: .voice, threadId: threadId) != nil else {
                error = model.lastError ?? "Could not send."
                return
            }
            speech.confirm()
        }
        expanded = false
        cancel()
    }
}
