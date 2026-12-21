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
    private var model: AppModel { controller.model }
    private var panel: PanelState { model.panelState }
    private var session: ListeningSession.State? { controller.speech?.session.state }

    var body: some View {
        VStack(spacing: 0) {
            if controller.expanded {
                chatHeader
                Divider()
                if let capture = controller.capture {
                    recording(capture).padding(12)
                } else {
                    expandedContent
                }
            } else {
                pillBar
                if let capture = controller.capture {
                    recording(capture).padding([.horizontal, .bottom], 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: controller.expanded ? 16 : 28,
                                                           style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: controller.expanded ? 16 : 28, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .onExitCommand { controller.collapse() }
        .onChange(of: session) { previous, current in
            if current == .idle {
                // A new recognizer starts idle, including when retrying a failure.
                guard case .listening = previous else { return }
            }
            controller.speechChanged()
        }
        .onChange(of: model.selectedProfile) {
            controller.cancel()
        }
    }

    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(width: 18, height: 22)
            .overlay { DragHandle() }
            .help("Drag to move")
    }

    private var pillBar: some View {
        HStack(spacing: 8) {
            grip
            Button(action: controller.expandLatest) { pillSummary }
                .buttonStyle(.plain)
                .disabled(model.selectedProfile == nil)
                .help("Open chat")
            if controller.capture == nil {
                roundButton("mic.fill", help: "Dictate a new thread (⌥Space)", action: controller.toggleListening)
                    .disabled(model.selectedProfile == nil)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 56)
    }

    private var pillSummary: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                DoriAvatar(name: panel.name, size: 32)
                if panel.showsFinish {
                    Circle()
                        .fill(.green)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                        .accessibilityLabel("New completion")
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(panel.name).font(.headline).lineLimit(1)
                Text(pillSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if panel.runningCount > 0 {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("\(panel.runningCount)").font(.caption.monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(panel.runningCount) running")
            }
        }
        .contentShape(Rectangle())
    }

    private var pillSubtitle: String {
        if model.selectedProfile == nil { return "Add a Dori in Settings" }
        if let answer = panel.answer { return answer.replacingOccurrences(of: "\n", with: " ") }
        return panel.runningCount > 0 ? "Working on it…" : "Click to chat"
    }

    private var chatHeader: some View {
        HStack(spacing: 6) {
            grip
            roundButton(controller.showingHistory ? "bubble.left" : "list.bullet",
                        help: controller.showingHistory ? "Back to chat" : "History") {
                controller.showingHistory.toggle()
            }
            Text(headerTitle)
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            roundButton("square.and.pencil", help: "New thread", action: controller.startNewThread)
            roundButton("macwindow", help: "Open in main window", action: controller.openInMainWindow)
            roundButton("chevron.up", help: "Collapse (Esc)", action: controller.collapse)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 44)
    }

    private var headerTitle: String {
        if controller.showingHistory { return "History" }
        return model.selectedThread?.displayTitle ?? "New thread"
    }

    @ViewBuilder
    private var expandedContent: some View {
        if let profile = model.selectedProfile {
            if controller.showingHistory {
                PanelHistory(profile: profile, controller: controller)
            } else {
                if let thread = model.selectedThread {
                    HStack {
                        StatusBadge(status: thread.status)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                ConversationView(profile: profile, messages: model.messages, compact: true)
                ThreadComposer(profile: profile, compact: true)
            }
        } else {
            ContentUnavailableView {
                Label("No Dori registered", systemImage: "bubble.left.and.bubble.right")
            } actions: {
                SettingsLink { Text("Open Settings") }
            }
        }
    }

    private func recording(_ capture: PanelCapture) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(capture.replyId == nil ? "New thread" : "Reply", systemImage: "waveform")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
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

    private func roundButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct PanelHistory: View {
    let profile: DoriProfile
    let controller: PanelController
    @State private var query = ""

    private var model: AppModel { controller.model }

    var body: some View {
        let matches = model.threads.filter { $0.matches(query) }
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if model.profiles.count > 1 { ProfileMenu(profile: profile) }
                TextField("Search threads", text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            .padding([.horizontal, .top], 12)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { thread in
                        Button {
                            controller.show(threadId: thread.id)
                        } label: {
                            ThreadRow(thread: thread)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    thread.id == model.selectedThreadId ? Color.accentColor.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .overlay {
                if model.threads.isEmpty {
                    Text("No threads yet").foregroundStyle(.secondary)
                } else if matches.isEmpty {
                    Text("No threads match “\(query)”").foregroundStyle(.secondary)
                }
            }
        }
    }
}
