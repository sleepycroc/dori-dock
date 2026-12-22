import Foundation

public struct ConversationState: Sendable {
    public private(set) var settings = DockSettings()
    public private(set) var threads: [DockThread] = []
    public private(set) var selectedThreadId: String?

    public init() {}

    public var selectedProfile: DoriProfile? {
        settings.profiles.first { $0.id == settings.selectedProfileId } ?? settings.profiles.first
    }

    public mutating func reload(from store: SettingsStore) throws {
        let loaded = try store.load()
        try store.validate(loaded)
        let previous = selectedProfile?.id
        settings = loaded
        // Editing the selected profile (for example its send mode) keeps its conversation open.
        if selectedProfile?.id != previous { replaceThreads([]) }
    }

    public mutating func select(_ id: String, in store: SettingsStore) throws {
        try store.select(id)
        try reload(from: store)
    }

    public mutating func replaceThreads(_ updated: [DockThread]) {
        threads = updated.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
        if !threads.contains(where: { $0.id == selectedThreadId }) { selectedThreadId = nil }
    }

    /// A nil selection composes a new thread, even when the store refreshes.
    public mutating func selectThread(_ id: String?) {
        selectedThreadId = threads.first { $0.id == id }?.id
    }
}

extension DockThread {
    public var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        return "Thread \(id)"
    }

    /// Whether a search query (case- and diacritic-insensitive, trimmed) finds this thread; empty matches all.
    public func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || displayTitle.localizedStandardContains(needle)
    }

    /// A finish the owner has not looked at since it happened.
    public var hasUnseenFinish: Bool {
        guard status == .done else { return false }
        guard let seen = lastSeenAt else { return true }
        guard let finished = finishedAt else { return false }
        return finished > seen
    }

    public var statusSymbol: String { status.symbol }
}

extension ThreadStatus {
    public var symbol: String {
        switch self {
        case .working: "arrow.triangle.2.circlepath"
        case .waiting: "bubble.left"
        case .done: "checkmark.circle"
        }
    }
}
