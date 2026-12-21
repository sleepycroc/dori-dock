import DoriDockCore
import SwiftUI

/// The scene exists even when no window content has been created yet.
struct MainWindowScene<Content: View>: Scene {
    let model: AppModel
    @ViewBuilder let content: () -> Content
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("dori-dock", id: MainWindowView.windowId, content: content)
            .onChange(of: model.windowRequest, initial: true) { _, request in
                guard request != nil else { return }
                openWindow(id: MainWindowView.windowId)
                NSApp.activate()
            }
    }
}

struct MainWindowView: View {
    static let windowId = "main"
    @Environment(AppModel.self) private var model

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
                profileBar
                Divider()
                HSplitView {
                    sidebar
                    VStack(spacing: 0) {
                        ConversationView(profile: profile, messages: model.messages)
                        Divider()
                        composer(for: profile)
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
    }

    private func composer(for profile: DoriProfile) -> some View {
        @Bindable var model = model
        let thread = model.selectedThreadId
        let locale = model.settings.speechLocale
        return ComposerView(
            profile: profile, threadId: thread, locale: locale,
            draft: $model.drafts[dynamicMember: \ConversationDrafts[profile.id, thread]]
        )
        .id(ComposerTarget(profile: profile, thread: thread, locale: locale))
    }

    private var profileBar: some View {
        @Bindable var model = model
        let errors = model.laneReadErrors
        return HStack {
            Picker("Dori", selection: $model.selectedProfileId) {
                ForEach(model.profiles) { Text($0.name).tag(Optional($0.id)) }
            }
            .frame(maxWidth: 260)
            Spacer()
            if !errors.isEmpty {
                Menu {
                    ForEach(errors.indices, id: \.self) { index in
                        Text(String(describing: errors[index]))
                    }
                } label: {
                    Label("Lane errors (\(errors.count))", systemImage: "exclamationmark.triangle")
                }
                .fixedSize()
            }
            SettingsLink { Image(systemName: "gearshape") }.help("Settings")
        }
        .padding(12)
    }

    private var sidebar: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            Button {
                model.selectThread(nil)
            } label: {
                Label("New thread", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
            }
            .padding(12)
            List(model.threads, selection: $model.selectedThreadId) { thread in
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
