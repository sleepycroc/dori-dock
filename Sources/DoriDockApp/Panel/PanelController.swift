import AppKit
import DoriDockCore
import SwiftUI

/// Takes keyboard focus only for its text field, without activating the app the owner is working in.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
@Observable
final class PanelController {
    let model: AppModel
    let speaker: ReplySpeaker
    let conversation: ConversationController
    private var replyTo: String? { expanded && !showingHistory ? model.selectedThreadId : nil }
    private let window = FloatingPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false
    )
    private(set) var expanded = false
    var showingHistory = false
    private(set) var capture: PanelCapture?
    private(set) var speech: SpeechRecognizer?
    private(set) var error: String?
    private(set) var stopping = false
    private(set) var sending = false

    init(model: AppModel, speaker: ReplySpeaker) {
        self.model = model
        self.speaker = speaker
        conversation = ConversationController(model: model, speaker: speaker)
    }

    func show() {
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.becomesKeyOnlyIfNeeded = true
        let host = NSHostingView(rootView: PanelView(controller: self).environment(model).environment(speaker))
        host.sizingOptions = []
        window.contentView = host
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            window.setFrame(NSRect(x: area.maxX - 320, y: area.maxY - 76, width: 300, height: 56), display: false)
        }
        let name = "DoriDockFloatingPanel"
        window.setFrameUsingName(name, force: true)
        window.setFrameAutosaveName(name)
        resize()
        window.orderFrontRegardless()
    }

    /// Opening from the pill shows the thread the pill summarizes.
    func expandLatest() {
        if !conversation.state.active, let target = model.panelState.openTarget,
           target.profileId == model.selectedProfileId {
            model.selectThread(target.threadId)
        }
        showingHistory = false
        setExpanded(true)
    }

    func collapse() {
        setExpanded(false)
    }

    func startNewThread() {
        model.selectThread(nil)
        showingHistory = false
    }

    func show(threadId: String) {
        model.selectThread(threadId)
        showingHistory = false
    }

    func openInMainWindow() {
        if let id = model.selectedThreadId {
            model.openThread(id, profileId: model.selectedProfileId)
        } else {
            model.showMainWindow()
        }
        collapse()
    }

    private func setExpanded(_ value: Bool) {
        expanded = value
        resize()
        if value, window.isVisible { window.makeKey() }
    }

    func resize() {
        let compactHeight: CGFloat = conversation.state.active ? 156 : (capture != nil ? 220 : 56)
        let size = expanded
            ? NSSize(width: 380, height: 540)
            : NSSize(width: 300, height: compactHeight)
        var origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - size.height)
        if let area = (window.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
            origin.y = max(area.minY, min(origin.y, area.maxY - size.height))
        }
        window.setFrame(NSRect(origin: origin, size: size), display: window.isVisible)
    }

    func toggleListening() {
        if model.settings.voice.autoSend {
            guard model.selectedProfile != nil else { return }
            if capture != nil { cancel() }
            conversation.toggle(threadId: replyTo)
            showingHistory = false
            if conversation.state.active { window.makeKey() }
            return
        }
        if conversation.state.active { conversation.reset() }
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
        capture = PanelCapture(profile: profile, panel: model.panelState, replyTo: replyTo)
        let recognizer = SpeechRecognizer(locale: Locale(identifier: model.settings.speechLocale),
                                          engine: model.settings.voice.recognition)
        speech = recognizer
        resize()
        Task { [weak self] in
            guard self?.speech === recognizer else { return }
            await recognizer.start()
        }
    }

    func cancel() {
        conversation.reset()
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
            guard !sending else { return }
            sending = true
            Task { [weak self] in
                let sent = await self?.model.send(text: text, source: .voice, threadId: threadId)
                guard let self else { return }
                sending = false
                // The owner may have cancelled or started another recording meanwhile.
                guard self.speech === speech else { return }
                guard sent != nil else {
                    error = model.lastError ?? "Could not send."
                    return
                }
                speech.confirm()
                cancel()
            }
            return
        }
        cancel()
    }
}
