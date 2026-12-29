import DoriDockCore
import Foundation
import Observation

/// Serialize journal imports across rapid profile switches without blocking the UI.
private actor LaneSync {
    func run(_ service: ThreadService) throws -> [ThreadSyncIssue] {
        try Task.checkCancellation()
        return try service.sync()
    }
}

@MainActor
@Observable
final class AppModel {
    let paths: DockPaths
    private let locations: ProfileLocations
    private let runsPeriodicSync: Bool
    let settingsStore: SettingsStore
    private var state = ConversationState()
    var drafts = ConversationDrafts()
    private(set) var messages: [DockMessage] = []
    private(set) var slackThreads: [String: SlackThread] = [:]
    private(set) var slackThreadRoutes: [String: SlackVia] = [:]
    private(set) var slackOpenTodoCounts: [String: Int] = [:]
    private(set) var slackLinkedThreadIds: Set<String> = []
    private(set) var threadLabels: [String: [String]] = [:]
    private(set) var threadPlacements: [String: ThreadPlacement] = [:]
    private(set) var threadCustomStatuses: [String: String] = [:]
    private(set) var blocks = DockBlocks()
    private(set) var selectedSlackTodos: [SlackTodo] = []
    private(set) var pillState: PillState?
    private(set) var panelState = PanelState(profile: nil, pill: nil, latest: nil, messages: [])
    private(set) var laneReadErrors: [ThreadSyncIssue] = []
    private var sendError: String?
    private var generalError: String?
    var lastError: String? {
        get { sendError ?? generalError }
        set {
            if newValue == nil, sendError != nil {
                sendError = nil
            } else {
                generalError = newValue
            }
        }
    }
    private(set) var windowRequest: UUID?

    var settings: DockSettings { state.settings }
    var profiles: [DoriProfile] { settings.profiles }
    var selectedProfile: DoriProfile? { state.selectedProfile }
    var effectiveViews: [DockView] { blocks.effectiveViews }
    var customStatuses: [CustomStatus] { blocks.statuses }
    var threads: [DockThread] { state.threads }
    var availableLabelPrefixes: [String] {
        var prefixes = Set<String>()
        for labels in threadLabels.values {
            for label in labels {
                if let colon = label.firstIndex(of: ":"), colon != label.startIndex {
                    let prefix = String(label[...colon])
                    if label.count > prefix.count { prefixes.insert(prefix) }
                }
            }
        }
        return prefixes.sorted()
    }
    var selectedProfileId: String? {
        get { selectedProfile?.id }
        set { if let newValue { select(newValue) } }
    }
    var selectedThreadId: String? {
        get { state.selectedThreadId }
        set { selectThread(newValue) }
    }
    var selectedThread: DockThread? { threads.first { $0.id == selectedThreadId } }
    var selectedSlackThread: SlackThread? { selectedThreadId.flatMap { slackThreads[$0] } }

    private let sync = LaneSync()
    @ObservationIgnored private var activeProfileId: String?
    @ObservationIgnored private var services: [DoriProfile: ThreadService] = [:]
    @ObservationIgnored private var observer: StoreNotifier.Token?
    @ObservationIgnored private var periodic: Task<Void, Never>?
    private let slackListeners: SlackListeners
    let githubListeners: GitHubListeners
    var slackStatus: [String: SlackStatus] { slackListeners.status }

    init(
        paths: DockPaths = DockPaths(),
        locations: ProfileLocations = ProfileLocations(),
        runsPeriodicSync: Bool = true
    ) {
        self.paths = paths
        self.locations = locations
        self.runsPeriodicSync = runsPeriodicSync
        settingsStore = SettingsStore(paths: paths, locations: locations)
        slackListeners = SlackListeners(paths: paths)
        githubListeners = GitHubListeners(paths: paths)
        reloadSettings()
    }

    isolated deinit {
        periodic?.cancel()
    }

    func reloadSettings() {
        do {
            try state.reload(from: settingsStore)
            activateProfile()
        } catch {
            reconcileListeners([])
            lastError = String(describing: error)
        }
    }

    func githubAccount(profileId: String) -> GitHubAccount {
        GitHubAccount(paths: paths, profileId: profileId, locations: locations)
    }

    func select(_ profileId: String) {
        do {
            try state.select(profileId, in: settingsStore)
            activateProfile()
        } catch {
            lastError = String(describing: error)
        }
    }

    private func service(for profile: DoriProfile) throws -> ThreadService {
        if let cached = services[profile] { return cached }
        let service = try ThreadService(profile: profile, paths: paths, locations: locations)
        services[profile] = service
        return service
    }

    private func activateProfile() {
        periodic?.cancel()
        if runsPeriodicSync { reconcileListeners(profiles) }
        observer = nil
        services = services.filter { profiles.contains($0.key) }
        let currentProfileId = selectedProfile?.id
        if currentProfileId != activeProfileId {
            activeProfileId = currentProfileId
            messages = []
            slackThreads = [:]
            slackThreadRoutes = [:]
            slackOpenTodoCounts = [:]
            slackLinkedThreadIds = []
            threadLabels = [:]
            threadPlacements = [:]
            threadCustomStatuses = [:]
            blocks = selectedProfile?.blocks ?? DockBlocks()
            selectedSlackTodos = []
            laneReadErrors = []
            pillState = nil
            panelState = PanelState(profile: selectedProfile, pill: nil, latest: nil, messages: [])
            sendError = nil
            generalError = nil
        }
        let latestBlocks = selectedProfile?.blocks ?? DockBlocks()
        if latestBlocks != blocks { blocks = latestBlocks }
        guard let profile = selectedProfile else { return }
        do {
            observer = try StoreNotifier.observe(profileId: profile.id) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        } catch {
            lastError = String(describing: error)
        }
        refresh()
        guard runsPeriodicSync else { return }
        periodic = Task { [weak self, sync] in
            while !Task.isCancelled {
                do {
                    guard let service = try self?.service(for: profile) else { return }
                    let issues = try await sync.run(service)
                    guard !Task.isCancelled else { return }
                    self?.laneReadErrors = issues
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.lastError = String(describing: error)
                }
                self?.refresh()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.refreshListenerSettings()
            }
        }
    }

    private func reconcileListeners(_ profiles: [DoriProfile]) {
        slackListeners.reconcile(profiles)
        githubListeners.reconcile(profiles)
    }

    private func refreshListenerSettings() {
        do {
            // Also pick up token rotations and connection checks performed by the CLI.
            if try settingsStore.load() != settings { reloadSettings() }
            else { reconcileListeners(profiles) }
        } catch {
            reconcileListeners([])
            lastError = String(describing: error)
        }
    }

    private func refresh() {
        guard var profile = selectedProfile else { return }
        do {
            // Refresh runs every few seconds; assign only what changed so unchanged views,
            // including long conversations, are not rebuilt.
            var next = state
            if let diskSettings = try? settingsStore.load(), diskSettings != next.settings {
                let previousId = next.selectedProfile?.id
                try? next.reload(from: settingsStore)
                if next.selectedProfile?.id != previousId {
                    reloadSettings()
                    return
                }
                if let refreshedProfile = next.selectedProfile {
                    profile = refreshedProfile
                }
            }
            let service = try service(for: profile)
            next.replaceThreads(try service.store.threads())
            if next.settings != state.settings
                || next.threads != state.threads
                || next.selectedThreadId != state.selectedThreadId {
                state = next
            }
            let nextBlocks = profile.blocks ?? DockBlocks()
            if nextBlocks != blocks { blocks = nextBlocks }
            let nextLabels = Dictionary(uniqueKeysWithValues: next.threads.map { ($0.id, $0.labels) })
            if nextLabels != threadLabels { threadLabels = nextLabels }
            let nextPlacements = Dictionary(uniqueKeysWithValues: next.threads.map { ($0.id, $0.placement) })
            if nextPlacements != threadPlacements { threadPlacements = nextPlacements }
            let nextCustomStatuses = Dictionary(uniqueKeysWithValues: next.threads.compactMap { thread in
                thread.customStatus.map { (thread.id, $0) }
            })
            if nextCustomStatuses != threadCustomStatuses { threadCustomStatuses = nextCustomStatuses }
            let current = try selectedThreadId.map { try service.store.messages(threadId: $0) } ?? []
            if current != messages { messages = current }
            let links = Dictionary(uniqueKeysWithValues: try service.store.slackThreads().map { ($0.threadId, $0) })
            if links != slackThreads { slackThreads = links }
            let routes = try service.store.slackThreadRoutes()
            if routes != slackThreadRoutes { slackThreadRoutes = routes }
            let linkedIds = try service.store.slackLinked(threadIds: next.threads.map(\.id))
            if linkedIds != slackLinkedThreadIds { slackLinkedThreadIds = linkedIds }
            var counts: [String: Int] = [:]
            var currentTodos: [SlackTodo] = []
            for (threadId, link) in links where link.origin != .owner {
                let todos = try service.store.slackTodos(threadId: threadId)
                let openCount = todos.reduce(into: 0) { count, todo in
                    if todo.status == .open { count += 1 }
                }
                if openCount > 0 { counts[threadId] = openCount }
                if threadId == selectedThreadId { currentTodos = todos }
            }
            if counts != slackOpenTodoCounts { slackOpenTodoCounts = counts }
            if currentTodos != selectedSlackTodos { selectedSlackTodos = currentTodos }
            let pill = try service.pillState()
            if pill != pillState { pillState = pill }
            let latest = threads.first
            let preview = latest?.id == selectedThreadId
                ? messages
                : try latest.map { try service.store.messages(threadId: $0.id) } ?? []
            let panel = PanelState(profile: profile, pill: pillState, latest: latest, messages: preview)
            if panel != panelState { panelState = panel }
        } catch {
            lastError = String(describing: error)
        }
    }

    func selectThread(_ id: String?) {
        state.selectThread(id)
        messages = []
        selectedSlackTodos = []
        if let id = selectedThreadId, let profile = selectedProfile {
            do { try service(for: profile).markSeen(threadId: id) }
            catch { lastError = String(describing: error) }
        }
        refresh()
    }

    func completeSlackTodo(_ todoId: String, threadId: String) {
        guard let profile = selectedProfile else { return }
        do {
            try service(for: profile).store.completeSlackTodo(threadId: threadId, todoId: todoId)
            refresh()
        } catch {
            lastError = String(describing: error)
        }
    }

    func labels(for threadId: String) -> [String] {
        threadLabels[threadId] ?? []
    }

    func placement(for threadId: String) -> ThreadPlacement? {
        threadPlacements[threadId]
    }

    func customStatus(for threadId: String) -> String? {
        threadCustomStatuses[threadId]
    }

    func isSlackLinked(_ threadId: String) -> Bool {
        slackLinkedThreadIds.contains(threadId)
    }

    func customStatusName(for thread: DockThread) -> String? {
        guard let id = thread.customStatus else { return nil }
        return blocks.statuses.first { $0.id == id }?.name
    }

    /// Thread actions carry the profile they were built for, so a later profile switch cannot redirect them,
    /// and are checked against that profile's latest saved settings under the settings lock before writing.
    func setThreadCustomStatus(_ statusId: String?, threadId: String, profileId: String) {
        do {
            try settingsStore.withLatest(id: profileId) { latest in
                if let statusId {
                    guard (latest.blocks ?? DockBlocks()).statuses.contains(where: { $0.id == statusId }) else {
                        throw SidebarViewValidationError.missingStatus
                    }
                }
                try service(for: latest).store.setCustomStatus(threadId: threadId, statusId: statusId)
            }
            refresh()
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    func setThreadPlacement(_ placement: ThreadPlacement, threadId: String, profileId: String) {
        do {
            try settingsStore.withLatest(id: profileId) { latest in
                try service(for: latest).store.setPlacement(threadId: threadId, placement)
            }
            refresh()
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    @discardableResult
    func updateBlocks(_ transform: (inout DockBlocks) throws -> Void) -> Bool {
        guard let profileId = selectedProfile?.id else { return false }
        do {
            try modifyBlocks(profileId: profileId, transform)
            return true
        } catch {
            lastError = String(describing: error)
            return false
        }
    }

    /// Edits the blocks of the profile the edit was started for, on its latest saved state.
    func modifyBlocks(profileId: String, _ transform: (inout DockBlocks) throws -> Void) throws {
        try settingsStore.update(id: profileId) { latest in
            var updated = latest
            var currentBlocks = latest.blocks ?? DockBlocks()
            try transform(&currentBlocks)
            updated.blocks = currentBlocks
            return updated
        }
        try state.reload(from: settingsStore)
        refresh()
    }

    /// Validates the draft against the statuses saved for its profile when the view is written.
    func addView(_ draft: AddViewDraft) throws -> DockView {
        var created: DockView?
        try modifyBlocks(profileId: draft.profileId) { blocks in
            let view = try draft.validatedView(customStatuses: blocks.statuses)
            blocks.views = blocks.effectiveViews + [view]
            created = view
        }
        return created!
    }

    func renameView(id: String, name: String, profileId: String) throws {
        try modifyBlocks(profileId: profileId) { blocks in
            var views = blocks.effectiveViews
            guard let index = views.firstIndex(where: { $0.id == id }) else {
                throw SidebarViewValidationError.missingView
            }
            views[index].name = name
            blocks.views = views
        }
    }

    func deleteView(id: String, profileId: String) throws {
        try modifyBlocks(profileId: profileId) { blocks in
            var views = blocks.effectiveViews
            guard views.contains(where: { $0.id == id }) else {
                throw SidebarViewValidationError.missingView
            }
            views.removeAll { $0.id == id }
            blocks.views = views
        }
    }

    func setViewGroupBy(id: String, prefix: String?, profileId: String) throws {
        if let prefix {
            guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !prefix.contains(where: \.isNewline),
                  !sidebarTextContainsToken(prefix) else {
                throw SettingsValidationError.slackTokenInRules
            }
        }
        try modifyBlocks(profileId: profileId) { blocks in
            var views = blocks.effectiveViews
            guard let index = views.firstIndex(where: { $0.id == id }) else {
                throw SidebarViewValidationError.missingView
            }
            views[index].groupByLabelPrefix = prefix
            blocks.views = views
        }
    }

    func showMainWindow() {
        windowRequest = UUID()
    }

    /// Prefer the active profile when two stores contain the same bare ID.
    func openThread(_ id: String, profileId: String? = nil) {
        defer { windowRequest = UUID() }
        let candidates = [selectedProfile].compactMap { $0 } + profiles.filter { $0 != selectedProfile }
        var failures: [String] = []
        for profile in candidates where profileId == nil || profile.id == profileId {
            do {
                guard try service(for: profile).store.thread(id: id) != nil else { continue }
            } catch {
                failures.append("\(profile.name): \(error)")
                continue
            }
            if profile != selectedProfile { select(profile.id) }
            guard selectedProfile == profile else { return }
            refresh()
            selectThread(id)
            return
        }
        lastError = failures.isEmpty ? "Thread \(id) was not found." : failures.joined(separator: "\n")
    }

    func canSend(to profile: DoriProfile, threadId: String?) -> Bool {
        guard selectedProfile == profile, selectedThreadId == threadId else {
            sendError = "Not sent. The selected Dori or thread changed. Return to the original draft to send it."
            return false
        }
        return true
    }

    /// Delivery can wait on omo, so it runs off the main thread.
    @discardableResult
    func send(
        text: String, source: InputSource, rawInput: String? = nil, threadId: String? = nil,
        attachments: [PendingAttachment] = []
    ) async -> String? {
        guard let profile = selectedProfile else {
            sendError = "Register a Dori in Settings before sending."
            return nil
        }
        do {
            let service = try service(for: profile)
            let id = try await Task.detached {
                try service.send(text: text, source: source, threadId: threadId, rawInput: rawInput,
                                 attachments: attachments)
            }.value
            sendError = nil
            guard selectedProfile?.id == profile.id else { return id }
            refresh()
            selectThread(id)
            return id
        } catch {
            sendError = String(describing: error)
            return nil
        }
    }
}
