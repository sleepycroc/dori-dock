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

struct SidebarViewEntry: Equatable, Identifiable {
    let view: DockView
    let count: Int
    var id: String { view.id }
}

struct SidebarThreadGroup: Equatable, Identifiable {
    let title: String?
    let threads: [DockThread]
    var id: String { title ?? "__ungrouped__" }
}

struct SidebarSections {
    static let defaultViewId = "main"

    let isSearching: Bool
    let matches: [DockThread]
    let views: [SidebarViewEntry]
    let selectedView: DockView?
    let groups: [SidebarThreadGroup]
    let visibleThreads: [DockThread]

    init(
        threads: [DockThread],
        slackThreads: [String: SlackThread],
        blocks: DockBlocks = DockBlocks(),
        selectedViewId: String? = nil,
        query: String,
        now: Date = Date()
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = !trimmed.isEmpty
        let effectiveViews = blocks.effectiveViews
        views = effectiveViews.map { view in
            let total = blocks.threads(in: view, threads: threads, now: now)
                .reduce(0) { $0 + $1.threads.count }
            return SidebarViewEntry(view: view, count: total)
        }
        let resolvedView = effectiveViews.first { $0.id == selectedViewId }
            ?? effectiveViews.first { $0.id == Self.defaultViewId }
            ?? effectiveViews.first
        selectedView = resolvedView

        if isSearching {
            matches = threads.filter { $0.matches(trimmed, slack: slackThreads[$0.id]) }
            groups = matches.isEmpty ? [] : [SidebarThreadGroup(title: nil, threads: matches)]
            visibleThreads = matches
        } else {
            matches = threads
            if let resolvedView {
                let rawGroups = blocks.threads(in: resolvedView, threads: threads, now: now)
                    .filter { !$0.threads.isEmpty }
                groups = rawGroups.map { SidebarThreadGroup(title: $0.group, threads: $0.threads) }
                visibleThreads = rawGroups.flatMap(\.threads)
            } else {
                groups = []
                visibleThreads = []
            }
        }
    }
}

struct SidebarViewRow: View {
    let entry: SidebarViewEntry
    let isSelected: Bool
    let action: () -> Void

    var titleText: String { entry.view.name }
    var countText: String { "\(entry.count)" }

    var body: some View {
        HStack(spacing: 6) {
            Button(titleText, action: action)
                .buttonStyle(.borderless)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                .lineLimit(1)
                .help("\(titleText) (\(countText))")
            Spacer(minLength: 4)
            Text(verbatim: countText)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    (isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12)),
                    in: Capsule()
                )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

struct ThreadContextMenuModel: Equatable {
    struct StatusOption: Equatable, Identifiable {
        let statusId: String?
        let title: String
        let isSelected: Bool
        var id: String { statusId ?? "__automatic__" }
    }

    let threadId: String
    let profileId: String
    let statusOptions: [StatusOption]
    let placementActionTitle: String
    let targetPlacement: ThreadPlacement

    init(thread: DockThread, statuses: [CustomStatus], profileId: String) {
        threadId = thread.id
        self.profileId = profileId
        let activeCustomId = statuses.first { $0.id == thread.customStatus }?.id
        var options = [
            StatusOption(statusId: nil, title: "Automatic", isSelected: activeCustomId == nil),
        ]
        for status in statuses {
            options.append(
                StatusOption(
                    statusId: status.id,
                    title: status.name,
                    isSelected: activeCustomId == status.id
                )
            )
        }
        statusOptions = options
        if thread.placement == .main {
            placementActionTitle = "Move to Slack Dori"
            targetPlacement = .slackDori
        } else {
            placementActionTitle = "Move to main list"
            targetPlacement = .main
        }
    }

    @MainActor
    func applyStatus(_ statusId: String?, in model: AppModel) {
        model.setThreadCustomStatus(statusId, threadId: threadId, profileId: profileId)
    }

    @MainActor
    func applyPlacementMove(in model: AppModel) {
        model.setThreadPlacement(targetPlacement, threadId: threadId, profileId: profileId)
    }
}

struct ThreadSidebar: View {
    let profile: DoriProfile
    private let externalViewsState: Binding<SidebarViewsEditorState>?
    private let presentsModals: Bool
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var selectedViewId: String? = SidebarSections.defaultViewId
    @State private var internalViewsState = SidebarViewsEditorState()

    init(
        profile: DoriProfile,
        initialViewId: String? = SidebarSections.defaultViewId,
        initialQuery: String = "",
        viewsState: Binding<SidebarViewsEditorState>? = nil,
        presentsModals: Bool = true
    ) {
        self.profile = profile
        self.externalViewsState = viewsState
        self.presentsModals = presentsModals
        _selectedViewId = State(initialValue: initialViewId)
        _query = State(initialValue: initialQuery)
    }

    private var viewsState: Binding<SidebarViewsEditorState> {
        externalViewsState ?? $internalViewsState
    }

    var body: some View {
        let sections = SidebarSections(
            threads: model.threads,
            slackThreads: model.slackThreads,
            blocks: model.blocks,
            selectedViewId: selectedViewId,
            query: query
        )
        VStack(spacing: 0) {
            viewsSection(sections)
            Divider()
            conversationsList(sections)
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search threads")
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .onChange(of: profile.id) { _, _ in
            selectedViewId = SidebarSections.defaultViewId
            viewsState.wrappedValue.cancelDrafts()
        }
        .onChange(of: sections.selectedView?.id, initial: true) { _, resolvedId in
            if selectedViewId != resolvedId {
                selectedViewId = resolvedId
            }
        }
        .sheet(isPresented: Binding(
            get: { presentsModals && viewsState.wrappedValue.addDraft != nil },
            set: { if !$0 { viewsState.wrappedValue.cancelAdding() } }
        )) {
            if let draftBinding = addDraftBinding {
                AddViewSheet(
                    draft: draftBinding,
                    customStatuses: model.customStatuses,
                    onCancel: { viewsState.wrappedValue.cancelAdding() },
                    onAdd: {
                        if let created = viewsState.wrappedValue.commitAdd(in: model) {
                            selectedViewId = created.id
                        }
                    }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { presentsModals && viewsState.wrappedValue.renameDraft != nil },
            set: { if !$0 { viewsState.wrappedValue.cancelRenaming() } }
        )) {
            if let draftBinding = renameDraftBinding {
                RenameViewSheet(
                    draft: draftBinding,
                    onCancel: { viewsState.wrappedValue.cancelRenaming() },
                    onSave: { _ = viewsState.wrappedValue.commitRename(in: model) }
                )
            }
        }
    }

    private var addDraftBinding: Binding<AddViewDraft>? {
        guard let current = viewsState.wrappedValue.addDraft else { return nil }
        return Binding(
            get: { viewsState.wrappedValue.addDraft ?? current },
            set: { viewsState.wrappedValue.addDraft = $0 }
        )
    }

    private var renameDraftBinding: Binding<RenameViewDraft>? {
        guard let current = viewsState.wrappedValue.renameDraft else { return nil }
        return Binding(
            get: { viewsState.wrappedValue.renameDraft ?? current },
            set: { viewsState.wrappedValue.renameDraft = $0 }
        )
    }

    private func viewsSection(_ sections: SidebarSections) -> some View {
        let prefixes = model.availableLabelPrefixes
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Views")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewsState.wrappedValue.beginAdding(profileId: profile.id)
                } label: {
                    Label("Add View", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .help("Add View")
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 2)

            if sections.views.isEmpty {
                Text("No saved views")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            } else {
                ForEach(sections.views) { entry in
                    let menu = ViewContextMenuModel(view: entry.view, availablePrefixes: prefixes)
                    SidebarViewRow(
                        entry: entry,
                        isSelected: !sections.isSearching && sections.selectedView?.id == entry.view.id,
                        action: {
                            selectedViewId = entry.view.id
                            if sections.isSearching { query = "" }
                        }
                    )
                    .contextMenu {
                        Button("Rename…") {
                            viewsState.wrappedValue.beginRenaming(entry.view, profileId: profile.id)
                        }
                        Menu("Group by label") {
                            ForEach(menu.groupOptions) { option in
                                Button {
                                    _ = viewsState.wrappedValue.setGroupBy(
                                        id: entry.view.id,
                                        prefix: option.prefix,
                                        profileId: profile.id,
                                        in: model
                                    )
                                } label: {
                                    if option.isSelected {
                                        Label(option.title, systemImage: "checkmark")
                                    } else {
                                        Text(verbatim: option.title)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            _ = viewsState.wrappedValue.deleteView(id: entry.view.id, profileId: profile.id, in: model)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func conversationsList(_ sections: SidebarSections) -> some View {
        @Bindable var model = model
        return List(selection: $model.selectedThreadId) {
            if sections.isSearching {
                if !sections.matches.isEmpty {
                    Section("Search results") {
                        ForEach(sections.matches) { thread in
                            threadRow(thread, showsSlackBadge: true)
                        }
                    }
                }
            } else {
                ForEach(sections.groups) { group in
                    if let title = group.title {
                        Section(title) {
                            ForEach(group.threads) { thread in
                                threadRow(thread, showsSlackBadge: false)
                            }
                        }
                    } else if let selectedName = sections.selectedView?.name {
                        Section(selectedName) {
                            ForEach(group.threads) { thread in
                                threadRow(thread, showsSlackBadge: false)
                            }
                        }
                    } else {
                        ForEach(group.threads) { thread in
                            threadRow(thread, showsSlackBadge: false)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.threads.isEmpty {
                Text("No threads yet").foregroundStyle(.secondary)
            } else if sections.isSearching && sections.matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if !sections.isSearching && sections.visibleThreads.isEmpty {
                Text("No conversations in this view")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func threadRow(_ thread: DockThread, showsSlackBadge: Bool) -> some View {
        let menu = ThreadContextMenuModel(thread: thread, statuses: model.customStatuses, profileId: profile.id)
        return ThreadRow(
            thread: thread,
            slack: model.slackThreads[thread.id],
            slackVia: model.slackThreadRoutes[thread.id],
            openTodoCount: model.slackOpenTodoCounts[thread.id, default: 0],
            showsSlackBadge: showsSlackBadge,
            isSlackLinked: model.isSlackLinked(thread.id),
            customStatusName: model.customStatusName(for: thread)
        )
        .contextMenu {
            Menu("Move to status") {
                ForEach(menu.statusOptions) { option in
                    Button {
                        menu.applyStatus(option.statusId, in: model)
                    } label: {
                        if option.isSelected {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(verbatim: option.title)
                        }
                    }
                }
            }
            Button(menu.placementActionTitle) {
                menu.applyPlacementMove(in: model)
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
                openURL: { _ = NSWorkspace.shared.open($0) },
                openFile: { _ = NSWorkspace.shared.open($0) }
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
            ToolbarItem(placement: .principal) {
                StatusBadge(status: thread.status, customStatusName: model.customStatusName(for: thread))
            }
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
