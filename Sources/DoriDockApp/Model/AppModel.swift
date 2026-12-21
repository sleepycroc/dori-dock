import AppKit
import DoriDockCore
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
    let settingsStore = SettingsStore(paths: DockPaths(), locations: ProfileLocations())
    private var state = ConversationState()
    private(set) var messages: [DockMessage] = []
    private(set) var pillState: PillState?
    private(set) var laneReadErrors: [ThreadSyncIssue] = []
    var lastError: String?
    @ObservationIgnored var showMainWindow: (() -> Void)?

    var settings: DockSettings { state.settings }
    var profiles: [DoriProfile] { settings.profiles }
    var selectedProfile: DoriProfile? { state.selectedProfile }
    var threads: [DockThread] { state.threads }
    var selectedThreadId: String? { state.selectedThreadId }
    var runningCount: Int { pillState?.runningCount ?? 0 }
    var finishedSinceLastSeen: Bool { pillState?.finishedSinceLastSeen ?? false }

    private let sync = LaneSync()
    @ObservationIgnored private var services: [DoriProfile: ThreadService] = [:]
    @ObservationIgnored private var observer: StoreNotifier.Token?
    @ObservationIgnored private var periodic: Task<Void, Never>?

    init() {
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
            lastError = String(describing: error)
        }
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
        let service = try ThreadService(profile: profile)
        services[profile] = service
        return service
    }

    private func activateProfile() {
        periodic?.cancel()
        observer = nil
        services = services.filter { profiles.contains($0.key) }
        messages = []
        laneReadErrors = []
        pillState = nil
        lastError = nil
        guard let profile = selectedProfile else { return }
        do {
            observer = try StoreNotifier.observe(profileId: profile.id) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        } catch {
            lastError = String(describing: error)
        }
        refresh()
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
            }
        }
    }

    private func refresh() {
        guard let profile = selectedProfile else { return }
        do {
            let service = try service(for: profile)
            state.replaceThreads(try service.store.threads())
            messages = try selectedThreadId.map { try service.store.messages(threadId: $0) } ?? []
            pillState = try service.pillState()
        } catch {
            lastError = String(describing: error)
        }
    }

    func selectThread(_ id: String?) {
        state.selectThread(id)
        messages = []
        if let id = selectedThreadId, let profile = selectedProfile {
            do { try service(for: profile).markSeen(threadId: id) }
            catch { lastError = String(describing: error) }
        }
        refresh()
    }

    /// Prefer the active profile when two stores contain the same bare ID.
    func openThread(_ id: String, profileId: String? = nil) {
        defer {
            showMainWindow?()
            NSApp.activate()
        }
        do {
            let candidates = [selectedProfile].compactMap { $0 } + profiles.filter { $0 != selectedProfile }
            for profile in candidates where profileId == nil || profile.id == profileId {
                guard try service(for: profile).store.thread(id: id) != nil else { continue }
                if profile != selectedProfile { select(profile.id) }
                guard selectedProfile == profile else { return }
                refresh()
                selectThread(id)
                return
            }
            lastError = "Thread \(id) was not found."
        } catch {
            lastError = String(describing: error)
        }
    }

    @discardableResult
    func send(text: String, source: InputSource, rawInput: String? = nil, threadId: String? = nil) -> String? {
        guard let profile = selectedProfile else {
            lastError = "Register a Dori in Settings before sending."
            return nil
        }
        do {
            let id = try service(for: profile).send(
                text: text, source: source, threadId: threadId, rawInput: rawInput
            )
            lastError = nil
            refresh()
            selectThread(id)
            return id
        } catch {
            lastError = String(describing: error)
            return nil
        }
    }
}
