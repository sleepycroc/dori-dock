import DoriDockCore
import SwiftUI

private struct DragHandle: NSViewRepresentable {
    final class Grip: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ nsView: Grip, context: Context) {}
}

struct PanelView: View {
    let controller: PanelController
    private var panel: PanelState { controller.model.panelState }
    private var session: ListeningSession.State? { controller.speech?.session.state }

    var body: some View {
        VStack(spacing: 10) {
            header
            if let capture = controller.capture {
                recording(capture)
            } else if controller.expanded {
                preview
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .onChange(of: session) { previous, current in
            if current == .idle {
                // A new recognizer starts idle, including when retrying a failure.
                guard case .listening = previous else { return }
            }
            controller.speechChanged()
        }
        .onChange(of: controller.model.selectedProfile) {
            controller.cancel()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 22)
                .overlay { DragHandle() }
                .help("Drag to move")
            if controller.capture == nil, panel.openTarget != nil {
                Button(action: controller.openLatest) { pill }
                    .buttonStyle(.plain)
                    .help("Open latest thread")
            } else {
                pill
            }
            if controller.capture == nil {
                Button(action: controller.toggleListening) {
                    Image(systemName: "mic.fill")
                }
                .disabled(controller.model.selectedProfile == nil)
                .help(controller.expanded && panel.answer != nil ? "Dictate reply" : "Dictate new thread")
                Button(action: controller.togglePreview) {
                    Image(systemName: controller.expanded ? "chevron.up" : "chevron.down")
                }
                .help(controller.expanded ? "Collapse" : "Latest answer")
            }
        }
        .buttonStyle(.borderless)
    }

    private var pill: some View {
        HStack(spacing: 10) {
            Text(panel.name).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            Label("\(panel.runningCount)", systemImage: "gearshape.2")
                .accessibilityLabel("\(panel.runningCount) running")
            if panel.showsFinish {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("New completion")
            }
        }
        .frame(minHeight: 24)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var preview: some View {
        if panel.openTarget != nil {
            Button(action: controller.openLatest) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(panel.answer ?? "No answer yet").lineLimit(3)
                    Label("Open thread", systemImage: "arrow.up.right").foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text("No recent threads").foregroundStyle(.secondary)
        }
    }

    private func recording(_ capture: PanelCapture) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(capture.replyId == nil ? "New thread" : "Reply").font(.caption.bold())
            ScrollView {
                Text(caption).frame(maxWidth: .infinity, alignment: .leading)
                if let error = controller.error { Text(error).foregroundStyle(.red) }
            }
            HStack {
                Button("Cancel", action: controller.cancel)
                Spacer()
                if case .listening = session {
                    Button("Stop", action: controller.toggleListening).disabled(controller.stopping)
                }
                Button("Send", action: controller.send)
                    .buttonStyle(.borderedProminent)
                    .disabled(capture.action(for: session ?? .idle, confirmed: false) != .review)
            }
        }
    }

    private var caption: String {
        switch session {
        case .listening(let text): text.isEmpty ? "Listening…" : text
        case .captured(let text): text
        case .failed(let reason): reason.panelMessage
        default: "Starting…"
        }
    }
}
