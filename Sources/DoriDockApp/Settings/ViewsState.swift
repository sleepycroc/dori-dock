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
        guard draft.hasChanges else {
            activeDraft = nil
            return true
        }
        do {
            try BlocksProfileStore.write({ profile in
                var blocks = profile.blocks ?? DockBlocks()
                var views = blocks.effectiveViews
                if draft.isNew {
                    views.append(try draft.applied(to: draft.editorBaseline, customStatuses: blocks.statuses))
                } else {
                    guard let index = views.firstIndex(where: { $0.id == draft.editorBaseline.id }) else {
                        throw ViewRemoved(latest: profile)
                    }
                    views[index] = try draft.applied(to: views[index], customStatuses: blocks.statuses)
                }
                blocks.views = views
                profile.blocks = blocks
            }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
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
}
