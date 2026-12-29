import DoriDockCore
import Foundation
import SwiftUI

func sidebarTextContainsToken(_ text: String) -> Bool {
    var probe = SlackMode.ownerDefault
    probe.does = String(text.prefix(2000))
    do {
        try probe.validate()
        return false
    } catch SettingsValidationError.slackTokenInRules {
        return true
    } catch {
        return false
    }
}

enum SidebarViewValidationError: LocalizedError, Equatable {
    case emptyName
    case invalidDays
    case missingView
    case missingStatus
    case removedStatusFilter

    var errorDescription: String? {
        switch self {
        case .emptyName:
            "Enter a view name."
        case .invalidDays:
            "Enter a positive number of days, or leave it blank."
        case .missingView:
            "This view was removed."
        case .missingStatus:
            "This status was removed."
        case .removedStatusFilter:
            "The selected status was removed. Choose another status or clear the status filter."
        }
    }
}

struct ViewContextMenuModel: Equatable {
    struct GroupOption: Equatable, Identifiable {
        let prefix: String?
        let title: String
        let isSelected: Bool
        var id: String { prefix ?? "__none__" }
    }

    let view: DockView
    let groupOptions: [GroupOption]

    init(view: DockView, availablePrefixes: [String]) {
        self.view = view
        var prefixes = Set(availablePrefixes)
        if let current = view.groupByLabelPrefix, !current.isEmpty {
            prefixes.insert(current)
        }
        var options = [
            GroupOption(
                prefix: nil,
                title: "None",
                isSelected: (view.groupByLabelPrefix ?? "").isEmpty
            ),
        ]
        for prefix in prefixes.sorted() {
            options.append(
                GroupOption(
                    prefix: prefix,
                    title: prefix,
                    isSelected: view.groupByLabelPrefix == prefix
                )
            )
        }
        groupOptions = options
    }
}

struct RenameViewDraft: Equatable, Identifiable, Sendable {
    let viewId: String
    let profileId: String
    var name: String
    var errorMessage = ""

    var id: String { viewId }

    static func cleanName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func validatedName() throws -> String {
        let cleaned = Self.cleanName(name)
        guard !cleaned.isEmpty else { throw SidebarViewValidationError.emptyName }
        guard !sidebarTextContainsToken(cleaned) else { throw SettingsValidationError.slackTokenInRules }
        return cleaned
    }
}

struct AddViewDraft: Equatable, Sendable {
    let profileId: String
    var name = ""
    var placements: Set<ThreadPlacement> = []
    var statuses: Set<String> = []
    var sources: Set<DockSource> = []
    var labelsText = ""
    var lastDaysText = ""
    var errorMessage = ""

    static func parseLabels(_ raw: String) throws -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for token in raw.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let value = String(token)
            guard !value.isEmpty else { continue }
            guard !sidebarTextContainsToken(value) else { throw SettingsValidationError.slackTokenInRules }
            if seen.insert(value).inserted {
                result.append(value)
            }
        }
        return result
    }

    func validatedView(customStatuses: [CustomStatus]) throws -> DockView {
        let cleanedName = RenameViewDraft.cleanName(name)
        guard !cleanedName.isEmpty else { throw SidebarViewValidationError.emptyName }
        guard !sidebarTextContainsToken(cleanedName) else { throw SettingsValidationError.slackTokenInRules }

        let orderedPlacements = ThreadPlacement.allCases.filter { placements.contains($0) }
        let allowedStatusKeys = ThreadStatus.allCases.map(\.rawValue) + customStatuses.map { "custom:" + $0.id }
        let orderedStatuses = allowedStatusKeys.filter { statuses.contains($0) }
        // An empty status list means any status, so a selection that lost every status must not save as one.
        guard statuses.isEmpty || !orderedStatuses.isEmpty else {
            throw SidebarViewValidationError.removedStatusFilter
        }
        let orderedSources = DockSource.allCases.filter { sources.contains($0) }
        let parsedLabels = try Self.parseLabels(labelsText)

        let trimmedDays = lastDaysText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedDays: Int?
        if trimmedDays.isEmpty {
            parsedDays = nil
        } else {
            guard let days = Int(trimmedDays), days > 0 else {
                throw SidebarViewValidationError.invalidDays
            }
            parsedDays = days
        }

        let filter = DockView.Filter(
            placements: orderedPlacements.isEmpty ? nil : orderedPlacements,
            statuses: orderedStatuses.isEmpty ? nil : orderedStatuses,
            sources: orderedSources.isEmpty ? nil : orderedSources,
            labels: parsedLabels.isEmpty ? nil : parsedLabels,
            lastDays: parsedDays
        )
        return DockView(name: cleanedName, filter: filter)
    }
}

struct SidebarViewsEditorState: Equatable, Sendable {
    var addDraft: AddViewDraft?
    var renameDraft: RenameViewDraft?

    mutating func beginAdding(profileId: String) {
        addDraft = AddViewDraft(profileId: profileId)
    }

    mutating func cancelAdding() {
        addDraft = nil
    }

    mutating func beginRenaming(_ view: DockView, profileId: String) {
        renameDraft = RenameViewDraft(viewId: view.id, profileId: profileId, name: view.name)
    }

    mutating func cancelRenaming() {
        renameDraft = nil
    }

    mutating func cancelDrafts() {
        addDraft = nil
        renameDraft = nil
    }

    private static func errorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    @MainActor
    @discardableResult
    mutating func commitAdd(in model: AppModel) -> DockView? {
        guard var draft = addDraft else { return nil }
        do {
            let created = try model.addView(draft)
            addDraft = nil
            return created
        } catch {
            draft.errorMessage = Self.errorText(error)
            addDraft = draft
            return nil
        }
    }

    @MainActor
    @discardableResult
    mutating func commitRename(in model: AppModel) -> Bool {
        guard var draft = renameDraft else { return false }
        do {
            let cleaned = try draft.validatedName()
            try model.renameView(id: draft.viewId, name: cleaned, profileId: draft.profileId)
            renameDraft = nil
            return true
        } catch SidebarViewValidationError.missingView {
            renameDraft = nil
            model.lastError = SidebarViewValidationError.missingView.errorDescription
            return false
        } catch {
            draft.errorMessage = Self.errorText(error)
            renameDraft = draft
            return false
        }
    }

    @MainActor
    @discardableResult
    func deleteView(id: String, profileId: String, in model: AppModel) -> Bool {
        do {
            try model.deleteView(id: id, profileId: profileId)
            return true
        } catch {
            model.lastError = Self.errorText(error)
            return false
        }
    }

    @MainActor
    @discardableResult
    func setGroupBy(id: String, prefix: String?, profileId: String, in model: AppModel) -> Bool {
        do {
            try model.setViewGroupBy(id: id, prefix: prefix, profileId: profileId)
            return true
        } catch {
            model.lastError = Self.errorText(error)
            return false
        }
    }
}

struct RenameViewSheet: View {
    @Binding var draft: RenameViewDraft
    let onCancel: () -> Void
    let onSave: () -> Void

    private var nameBinding: Binding<String> {
        Binding(
            get: { draft.name },
            set: { value in
                draft.name = value
                draft.errorMessage = ""
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Rename View") {
                    TextField("Name", text: nameBinding, prompt: Text("View name"))
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !draft.errorMessage.isEmpty {
                    Text(verbatim: draft.errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 360, height: 170)
    }
}

struct AddViewSheet: View {
    @Binding var draft: AddViewDraft
    let customStatuses: [CustomStatus]
    let onCancel: () -> Void
    let onAdd: () -> Void

    private func fieldBinding(_ keyPath: WritableKeyPath<AddViewDraft, String>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: keyPath] },
            set: { value in
                draft[keyPath: keyPath] = value
                draft.errorMessage = ""
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("View") {
                    TextField("Name", text: fieldBinding(\.name), prompt: Text("e.g. Open PRs"))
                }
                Section("Placement") {
                    placementToggle(.main, label: "Main list")
                    placementToggle(.slackDori, label: "Slack Dori")
                }
                Section("Status") {
                    statusToggle("working", label: "In progress")
                    statusToggle("waiting", label: "Waiting")
                    statusToggle("done", label: "Done")
                    ForEach(customStatuses) { status in
                        statusToggle("custom:" + status.id, label: status.name)
                    }
                }
                Section("Source") {
                    sourceToggle(.dock, label: "dori-dock")
                    sourceToggle(.slack, label: "Slack")
                    sourceToggle(.github, label: "GitHub")
                }
                Section("Labels and Time") {
                    TextField("Labels", text: fieldBinding(\.labelsText), prompt: Text("Optional, e.g. repo: or channel:dev"))
                    TextField("Last N days", text: fieldBinding(\.lastDaysText), prompt: Text("Optional, e.g. 7"))
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !draft.errorMessage.isEmpty {
                    Text(verbatim: draft.errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Add View", action: onAdd)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 420, height: 480)
    }

    private func placementToggle(_ placement: ThreadPlacement, label: String) -> some View {
        Toggle(
            label,
            isOn: Binding(
                get: { draft.placements.contains(placement) },
                set: { enabled in
                    if enabled { draft.placements.insert(placement) }
                    else { draft.placements.remove(placement) }
                }
            )
        )
    }

    private func statusToggle(_ key: String, label: String) -> some View {
        Toggle(
            label,
            isOn: Binding(
                get: { draft.statuses.contains(key) },
                set: { enabled in
                    if enabled { draft.statuses.insert(key) }
                    else { draft.statuses.remove(key) }
                }
            )
        )
    }

    private func sourceToggle(_ source: DockSource, label: String) -> some View {
        Toggle(
            label,
            isOn: Binding(
                get: { draft.sources.contains(source) },
                set: { enabled in
                    if enabled { draft.sources.insert(source) }
                    else { draft.sources.remove(source) }
                }
            )
        )
    }
}
