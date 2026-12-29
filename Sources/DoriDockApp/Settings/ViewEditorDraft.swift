import DoriDockCore
import Foundation

struct ViewEditorDraft: Identifiable, Equatable, Sendable {
    static let removedStatusMessage = "A selected status was removed. Choose the statuses again."

    let isNew: Bool
    let editorBaseline: DockView
    var view: DockView
    var placements: Set<ThreadPlacement>
    var statuses: Set<String>
    var sources: Set<DockSource>
    var labelsText: String
    var lastDaysText: String
    var groupByText: String
    var errorMessage = ""
    private let opened: ViewEditorDraft.Fields

    private struct Fields: Equatable, Sendable {
        let placements: Set<ThreadPlacement>
        let statuses: Set<String>
        let sources: Set<DockSource>
        let labelsText, lastDaysText, groupByText: String
    }

    var id: String { view.id }

    init(view: DockView, isNew: Bool) {
        self.isNew = isNew
        self.editorBaseline = view
        self.view = view
        placements = Set(view.filter.placements ?? [])
        statuses = Set(view.filter.statuses ?? [])
        sources = Set(view.filter.sources ?? [])
        labelsText = (view.filter.labels ?? []).joined(separator: ", ")
        lastDaysText = view.filter.lastDays.map(String.init) ?? ""
        groupByText = view.groupByLabelPrefix ?? ""
        opened = Fields(
            placements: placements, statuses: statuses, sources: sources,
            labelsText: labelsText, lastDaysText: lastDaysText, groupByText: groupByText
        )
    }

    static func blank() -> ViewEditorDraft {
        ViewEditorDraft(view: DockView(name: ""), isNew: true)
    }

    /// Selected or saved status keys that match no current status, so the editor can still offer to clear them.
    func removedStatusKeys(customStatuses: [CustomStatus]) -> [String] {
        let known = Set(ThreadStatus.allCases.map(\.rawValue) + customStatuses.map { "custom:" + $0.id })
        var seen = Set<String>()
        return ((editorBaseline.filter.statuses ?? []) + statuses.sorted()).filter { key in
            !known.contains(key) && seen.insert(key).inserted
        }
    }

    var hasChanges: Bool {
        isNew || view.name != editorBaseline.name || current != opened
    }

    private var current: Fields {
        Fields(
            placements: placements, statuses: statuses, sources: sources,
            labelsText: labelsText, lastDaysText: lastDaysText, groupByText: groupByText
        )
    }

    /// Applies only the fields changed since the editor opened onto `target`, the latest saved view,
    /// so values another writer saved meanwhile stay exactly as they are.
    func applied(to target: DockView, customStatuses: [CustomStatus]) throws -> DockView {
        var result = target
        if isNew || view.name != editorBaseline.name {
            let name = view.name.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            result.name = try BlockValidation.cleanTokenFreeField(name, field: "view name")
        }
        if placements != opened.placements {
            result.filter.placements = placements.isEmpty ? nil : ThreadPlacement.allCases.filter(placements.contains)
        }
        if sources != opened.sources {
            result.filter.sources = sources.isEmpty ? nil : DockSource.allCases.filter(sources.contains)
        }
        if statuses != opened.statuses {
            let options = ThreadStatus.allCases.map(\.rawValue) + customStatuses.map { "custom:" + $0.id }
            let ordered = options.filter(statuses.contains)
            guard ordered.count == statuses.count else { throw BlockValidationError(Self.removedStatusMessage) }
            result.filter.statuses = try BlockValidation.validatedStatuses(ordered, custom: customStatuses)
        }
        if labelsText != opened.labelsText {
            let labels = labelsText.split { $0 == "," || $0.isWhitespace }.map(String.init)
            result.filter.labels = try BlockValidation.cleanTokens(labels, field: "labels")
        }
        if lastDaysText != opened.lastDaysText {
            let days = lastDaysText.trimmingCharacters(in: .whitespacesAndNewlines)
            if days.isEmpty {
                result.filter.lastDays = nil
            } else {
                guard let parsed = Int(days) else { throw BlockValidationError("Days must be a positive integer.") }
                result.filter.lastDays = try BlockValidation.validatedLastDays(parsed)
            }
        }
        if groupByText != opened.groupByText {
            let group = groupByText.trimmingCharacters(in: .whitespaces)
            result.groupByLabelPrefix = group.isEmpty
                ? nil
                : BlockValidation.groupByPrefix(try BlockValidation.cleanTokenFreeField(group, field: "group-by prefix"))
        }
        return result
    }
}
