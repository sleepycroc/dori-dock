import DoriDockCore
import Foundation

struct ViewEditorDraft: Identifiable, Equatable, Sendable {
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

    var id: String { view.id }

    init(view: DockView, isNew: Bool) {
        self.isNew = isNew
        self.editorBaseline = view
        self.view = view
        self.placements = Set(view.filter.placements ?? [])
        self.statuses = Set(view.filter.statuses ?? [])
        self.sources = Set(view.filter.sources ?? [])
        self.labelsText = (view.filter.labels ?? []).joined(separator: ", ")
        self.lastDaysText = view.filter.lastDays.map(String.init) ?? ""
        self.groupByText = view.groupByLabelPrefix ?? ""
    }

    static func blank() -> ViewEditorDraft {
        ViewEditorDraft(view: DockView(name: ""), isNew: true)
    }

    mutating func validatedView(customStatuses: [CustomStatus]) throws -> DockView {
        var candidate = view
        let trimmedName = candidate.name
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        candidate.name = try BlockValidation.cleanTokenFreeField(trimmedName, field: "view name")
        candidate.filter.placements = placements.isEmpty
            ? nil
            : ThreadPlacement.allCases.filter(placements.contains)
        candidate.filter.sources = sources.isEmpty
            ? nil
            : DockSource.allCases.filter(sources.contains)
        let orderedStatusOptions = ThreadStatus.allCases.map(\.rawValue) + customStatuses.map { "custom:" + $0.id }
        let chosenStatuses = orderedStatusOptions.filter(statuses.contains)
        candidate.filter.statuses = try BlockValidation.validatedStatuses(chosenStatuses, custom: customStatuses)
        let splitLabels = labelsText.split { $0 == "," || $0.isWhitespace }.map(String.init).filter { !$0.isEmpty }
        candidate.filter.labels = try BlockValidation.cleanTokens(splitLabels, field: "labels")
        let trimmedDays = lastDaysText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDays.isEmpty {
            candidate.filter.lastDays = nil
        } else {
            guard let parsed = Int(trimmedDays) else {
                throw BlockValidationError("Days must be a positive integer.")
            }
            candidate.filter.lastDays = try BlockValidation.validatedLastDays(parsed)
        }
        let trimmedGroup = groupByText.trimmingCharacters(in: .whitespaces)
        candidate.groupByLabelPrefix = trimmedGroup.isEmpty
            ? nil
            : BlockValidation.groupByPrefix(try BlockValidation.cleanTokenFreeField(trimmedGroup, field: "group-by prefix"))
        return candidate
    }
}
