import DoriDockCore
import Foundation

struct ViewsEditorState: Equatable, Sendable {
    static let removedViewBannerMessage = "This view was removed. Your changes were not saved."

    var activeDraft: ViewEditorDraft?
    var bannerMessage = ""
    var bannerIsError = false

    private struct ViewRemoved: Error {
        let latest: DoriProfile
    }

    static func placementLabel(_ placement: ThreadPlacement) -> String {
        switch placement {
        case .main: "Main list"
        case .slackDori: "Slack Dori"
        }
    }

    static func sourceLabel(_ source: DockSource) -> String {
        switch source {
        case .dock: "Dock"
        case .slack: "Slack"
        case .github: "GitHub"
        }
    }

    static func builtinStatusLabel(_ status: ThreadStatus) -> String {
        switch status {
        case .working: "In progress"
        case .waiting: "Waiting"
        case .done: "Done"
        }
    }

    static func filterSummary(for view: DockView, statuses: [CustomStatus]) -> String {
        var parts: [String] = []
        if let placements = view.filter.placements, !placements.isEmpty {
            parts.append("placement: " + placements.map(placementLabel).joined(separator: ", "))
        }
        if let statusKeys = view.filter.statuses, !statusKeys.isEmpty {
            let names = statusKeys.map { key -> String in
                if key.hasPrefix("custom:") {
                    let id = String(key.dropFirst("custom:".count))
                    return statuses.first(where: { $0.id == id })?.name ?? key
                }
                return ThreadStatus(rawValue: key).map(builtinStatusLabel) ?? key
            }
            parts.append("status: " + names.joined(separator: ", "))
        }
        if let sources = view.filter.sources, !sources.isEmpty {
            parts.append("source: " + sources.map(sourceLabel).joined(separator: ", "))
        }
        if let labels = view.filter.labels, !labels.isEmpty {
            parts.append("label: " + labels.joined(separator: ", "))
        }
        if let days = view.filter.lastDays { parts.append("last \(days)d") }
        if let group = view.groupByLabelPrefix, !group.isEmpty { parts.append("group by \(group)") }
        return parts.isEmpty ? "All conversations" : parts.joined(separator: " · ")
    }

    mutating func clearBanner() {
        bannerMessage = ""
        bannerIsError = false
    }

    private mutating func perform(
        _ change: (inout DockBlocks, DoriProfile) throws -> Void,
        form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        do {
            try BlocksProfileStore.write({ profile in
                var blocks = profile.blocks ?? DockBlocks()
                try change(&blocks, profile)
                profile.blocks = blocks
            }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            clearBanner()
            return true
        } catch let removed as ViewRemoved {
            form.adoptSavedBlocksProfile(removed.latest, baselineOwnerMention: &baselineOwnerMention)
            bannerMessage = Self.removedViewBannerMessage
            bannerIsError = true
            return false
        } catch {
            bannerMessage = BlocksProfileStore.errorMessage(error)
            bannerIsError = true
            return false
        }
    }

    mutating func beginAdding() {
        activeDraft = .blank()
        clearBanner()
    }

    mutating func beginEditing(_ view: DockView) {
        activeDraft = ViewEditorDraft(view: view, isNew: false)
        clearBanner()
    }

    mutating func cancelActiveDraft() {
        activeDraft = nil
    }

    @discardableResult
    mutating func renameView(
        id: String,
        to rawName: String,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ blocks, latest in
            let cleaned = try BlockValidation.cleanTokenFreeField(
                rawName.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " "),
                field: "view name"
            )
            var views = blocks.effectiveViews
            guard let index = views.firstIndex(where: { $0.id == id }) else { throw ViewRemoved(latest: latest) }
            views[index].name = cleaned
            blocks.views = views
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    @discardableResult
    mutating func deleteView(
        id: String,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ blocks, latest in
            var views = blocks.effectiveViews
            guard let index = views.firstIndex(where: { $0.id == id }) else { throw ViewRemoved(latest: latest) }
            views.remove(at: index)
            blocks.views = views
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    @discardableResult
    mutating func moveView(
        id: String,
        offset: Int,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ blocks, latest in
            var views = blocks.effectiveViews
            guard let index = views.firstIndex(where: { $0.id == id }) else { throw ViewRemoved(latest: latest) }
            let target = index + offset
            guard views.indices.contains(target) else { return }
            let item = views.remove(at: index)
            views.insert(item, at: target)
            blocks.views = views
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    @discardableResult
    mutating func commitActiveDraft(
        into form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        guard var draft = activeDraft else { return false }
        do {
            if draft.isNew {
                try BlocksProfileStore.write({ profile in
                    var blocks = profile.blocks ?? DockBlocks()
                    let validated = try draft.validatedView(customStatuses: blocks.statuses)
                    var views = blocks.effectiveViews
                    views.append(validated)
                    blocks.views = views
                    profile.blocks = blocks
                }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            } else {
                let baseline = draft.editorBaseline
                try BlocksProfileStore.write({ profile in
                    var blocks = profile.blocks ?? DockBlocks()
                    let validated = try draft.validatedView(customStatuses: blocks.statuses)
                    guard validated != baseline else { return }
                    var views = blocks.effectiveViews
                    guard let index = views.firstIndex(where: { $0.id == baseline.id }) else {
                        throw ViewRemoved(latest: profile)
                    }
                    views[index] = Self.applyEdits(from: validated, since: baseline, onto: views[index])
                    blocks.views = views
                    profile.blocks = blocks
                }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            }
            activeDraft = nil
            clearBanner()
            return true
        } catch let removed as ViewRemoved {
            form.adoptSavedBlocksProfile(removed.latest, baselineOwnerMention: &baselineOwnerMention)
            activeDraft = nil
            bannerMessage = Self.removedViewBannerMessage
            bannerIsError = true
            return false
        } catch {
            draft.errorMessage = BlocksProfileStore.errorMessage(error)
            activeDraft = draft
            return false
        }
    }

    private static func applyEdits(from edited: DockView, since baseline: DockView, onto target: DockView) -> DockView {
        var result = target
        if edited.name != baseline.name { result.name = edited.name }
        if edited.filter.placements != baseline.filter.placements { result.filter.placements = edited.filter.placements }
        if edited.filter.statuses != baseline.filter.statuses { result.filter.statuses = edited.filter.statuses }
        if edited.filter.sources != baseline.filter.sources { result.filter.sources = edited.filter.sources }
        if edited.filter.labels != baseline.filter.labels { result.filter.labels = edited.filter.labels }
        if edited.filter.lastDays != baseline.filter.lastDays { result.filter.lastDays = edited.filter.lastDays }
        if edited.groupByLabelPrefix != baseline.groupByLabelPrefix { result.groupByLabelPrefix = edited.groupByLabelPrefix }
        return result
    }
}
