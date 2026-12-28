import AppKit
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
        Group {
            if let profile = model.selectedProfile {
                NavigationSplitView {
                    ThreadSidebar(profile: profile)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
                } detail: {
                    ThreadDetail(profile: profile)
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
        .frame(minWidth: 760, minHeight: 500)
    }
}

struct SidebarSections {
    let isSearching: Bool
    let matches: [DockThread]
    let slack: [DockThread]
    let active: [DockThread]
    let done: [DockThread]

    init(threads: [DockThread], slackThreads: [String: SlackThread], query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = !trimmed.isEmpty
        matches = threads.filter { $0.matches(trimmed, slack: slackThreads[$0.id]) }
        slack = matches.filter { slackThreads[$0.id] != nil }
        let nonSlack = matches.filter { slackThreads[$0.id] == nil }
        active = nonSlack.filter { $0.status != .done }
        done = nonSlack.filter { $0.status == .done }
    }
}

private struct ThreadSidebar: View {
    let profile: DoriProfile
    @Environment(AppModel.self) private var model
    @State private var query = ""

    var body: some View {
        list
            .searchable(text: $query, placement: .sidebar, prompt: "Search threads")
            .safeAreaInset(edge: .top, spacing: 0) { header }
    }

    private var list: some View {
        @Bindable var model = model
        let sections = SidebarSections(threads: model.threads, slackThreads: model.slackThreads, query: query)
        return List(selection: $model.selectedThreadId) {
            if !sections.slack.isEmpty {
                Section("Slack") {
                    ForEach(sections.slack) { thread in
                        ThreadRow(
                            thread: thread,
                            slack: model.slackThreads[thread.id],
                            slackVia: model.slackThreadRoutes[thread.id],
                            openTodoCount: model.slackOpenTodoCounts[thread.id, default: 0],
                            showsSlackBadge: sections.isSearching
                        )
                    }
                }
            }
            if !sections.active.isEmpty {
                Section("In progress") {
                    ForEach(sections.active) { ThreadRow(thread: $0) }
                }
            }
            if !sections.done.isEmpty {
                Section("Done") {
                    ForEach(sections.done) { ThreadRow(thread: $0) }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.threads.isEmpty {
                Text("No threads yet").foregroundStyle(.secondary)
            } else if sections.matches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ProfileMenu(profile: profile)
            Spacer(minLength: 4)
            Button {
                model.selectThread(nil)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.borderless)
            .help("New thread")
            .keyboardShortcut("n", modifiers: .command)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct ProfileMenu: View {
    let profile: DoriProfile
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.profiles) { item in
                Button {
                    model.select(item.id)
                } label: {
                    if item == profile {
                        Label(item.name, systemImage: "checkmark")
                    } else {
                        Text(item.name)
                    }
                }
            }
            Divider()
            SettingsLink { Text("Manage Doris…") }
        } label: {
            HStack(spacing: 8) {
                DoriAvatar(name: profile.name, size: 24)
                Text(profile.name).font(.headline).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch Dori")
    }
}

private struct ThreadDetail: View {
    let profile: DoriProfile
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ConversationView(
                profile: profile,
                messages: model.messages,
                slackThread: model.selectedSlackThread,
                slackTodos: model.selectedSlackTodos,
                onCompleteTodo: { todoId in
                    guard let threadId = model.selectedThreadId else { return }
                    model.completeSlackTodo(todoId, threadId: threadId)
                },
                openURL: { _ = NSWorkspace.shared.open($0) }
            )
            ThreadComposer(profile: profile)
                .background(.bar)
        }
        .safeAreaInset(edge: .top, spacing: 0) { banner }
        .navigationTitle(model.selectedThread?.displayTitle ?? "New thread")
        .navigationSubtitle(profile.name)
        .toolbar { toolbar }
    }

    @ViewBuilder
    private var banner: some View {
        if let error = model.lastError {
            HStack(alignment: .firstTextBaseline) {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                Spacer()
                Button("Dismiss") { model.lastError = nil }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.1))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let thread = model.selectedThread {
            ToolbarItem(placement: .principal) { StatusBadge(status: thread.status) }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            laneErrors
            SettingsLink { Image(systemName: "gearshape") }.help("Settings")
        }
    }

    @ViewBuilder
    private var laneErrors: some View {
        let errors = model.laneReadErrors
        if !errors.isEmpty {
            Menu {
                ForEach(errors.indices, id: \.self) { index in
                    Text(String(describing: errors[index]))
                }
            } label: {
                Label("Lane errors (\(errors.count))", systemImage: "exclamationmark.triangle")
            }
            .help("Some lane files could not be read")
        }
    }
}
