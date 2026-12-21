import DoriDockCore
import SwiftUI

struct MainWindowView: View {
    static let windowId = "main"
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.lastError {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Dismiss") { model.lastError = nil }
                }
                .padding(10)
            }
            if let profile = model.selectedProfile {
                HStack {
                    Picker("Dori", selection: Binding(get: { profile.id }, set: model.select)) {
                        ForEach(model.profiles) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 260)
                    Spacer()
                    if !model.laneReadErrors.isEmpty {
                        Menu {
                            ForEach(model.laneReadErrors.indices, id: \.self) { index in
                                Text(String(describing: model.laneReadErrors[index]))
                            }
                        } label: {
                            Label("Lane errors (\(model.laneReadErrors.count))", systemImage: "exclamationmark.triangle")
                        }
                        .fixedSize()
                    }
                    SettingsLink { Image(systemName: "gearshape") }.help("Settings")
                }
                .padding(12)
                Divider()
                HSplitView {
                    sidebar
                    VStack(spacing: 0) {
                        ConversationView(profile: profile, messages: model.messages)
                        Divider()
                        ComposerView(profile: profile, threadId: model.selectedThreadId, locale: model.settings.speechLocale)
                            .id(ComposerTarget(profile: profile, thread: model.selectedThreadId, locale: model.settings.speechLocale))
                    }
                    .frame(minWidth: 420)
                }
            } else {
                ContentUnavailableView {
                    Label("No Dori registered", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Add a Dori in Settings to start a conversation.")
                } actions: {
                    SettingsLink { Text("Open Settings") }
                }
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .onAppear {
            model.showMainWindow = { [openWindow] in openWindow(id: Self.windowId) }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Button {
                model.selectThread(nil)
            } label: {
                Label("New thread", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
            }
            .padding(12)
            List(model.threads, selection: Binding(get: { model.selectedThreadId }, set: model.selectThread)) { thread in
                VStack(alignment: .leading, spacing: 5) {
                    Text(thread.displayTitle).lineLimit(1)
                    Label(thread.status.rawValue.capitalized, systemImage: thread.statusSymbol)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
                .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
            .overlay {
                if model.threads.isEmpty { Text("No threads yet").foregroundStyle(.secondary) }
            }
        }
        .frame(minWidth: 190, idealWidth: 230, maxWidth: 320)
    }
}

private struct ComposerTarget: Hashable {
    let profile: DoriProfile
    let thread: String?
    let locale: String
}

private struct ConversationView: View {
    let profile: DoriProfile
    let messages: [DockMessage]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(author(message)).font(.headline)
                                Text(message.createdAt, style: .time).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(verbatim: message.text).textSelection(.enabled)
                            ForEach(message.evidence, id: \.self) { evidence in
                                evidenceLink(evidence)
                            }
                        }
                        .id(message.id)
                    }
                }
                .padding(20)
            }
            .overlay {
                if messages.isEmpty {
                    ContentUnavailableView("No messages yet", systemImage: "text.bubble",
                                           description: Text("Type or dictate a message to \(profile.name)."))
                }
            }
            .onChange(of: messages.last?.id, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private func author(_ message: DockMessage) -> String {
        switch message.role {
        case .owner: "You"
        case .dori: profile.name
        case .lane: "Lane · \(message.laneKey ?? "Report")"
        case .system: "System"
        }
    }

    @ViewBuilder
    private func evidenceLink(_ value: String) -> some View {
        if let url = URL(string: value), let scheme = url.scheme, ["https", "http"].contains(scheme.lowercased()) {
            Link(value, destination: url)
        } else {
            Button(value) {
                let locations = ProfileLocations()
                let base = URL(fileURLWithPath: locations.expand(profile.workingDirectory), isDirectory: true)
                let url = URL(string: value)
                let file = url?.isFileURL == true ? url : URL(fileURLWithPath: locations.expand(value), relativeTo: base)
                if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            .buttonStyle(.link)
            .help("Reveal in Finder")
        }
    }
}
