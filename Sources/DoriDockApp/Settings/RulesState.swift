import DoriDockCore
import Foundation

enum RuleRequesterChoice: String, CaseIterable, Sendable {
    case any, owner, other

    init(_ requester: DockRule.ConditionsRequester?) {
        switch requester {
        case nil: self = .any
        case .owner: self = .owner
        case .other: self = .other
        }
    }

    var requester: DockRule.ConditionsRequester? {
        switch self {
        case .any: nil
        case .owner: .owner
        case .other: .other
        }
    }
}

struct RuleEditorDraft: Identifiable, Equatable, Sendable {
    static let maxDoesLength = 500

    let isNew: Bool
    let editorBaseline: DockRule
    var rule: DockRule
    var sendersText: String
    var originsText: String
    var requesterChoice: RuleRequesterChoice
    var doesInput: String
    var errorMessage = ""

    var id: String { rule.id }

    init(rule: DockRule, isNew: Bool) {
        self.isNew = isNew
        self.editorBaseline = rule
        self.rule = rule
        self.sendersText = (rule.conditions.senders ?? []).joined(separator: ", ")
        self.originsText = (rule.conditions.origins ?? []).joined(separator: ", ")
        self.requesterChoice = RuleRequesterChoice(rule.conditions.requester)
        self.doesInput = rule.does
    }

    static func blank() -> RuleEditorDraft {
        RuleEditorDraft(rule: DockRule(name: "", when: .appMention, action: .notifyOnly, placement: .slackDori), isNew: true)
    }

    static func clampDoes(_ text: String) -> String {
        text.count <= maxDoesLength ? text : String(text.prefix(maxDoesLength))
    }

    static func splitItems(_ text: String) -> [String] {
        text.split { $0 == "," || $0.isWhitespace }.map(String.init).filter { !$0.isEmpty }
    }

    mutating func validatedRule() throws -> DockRule {
        var candidate = rule
        let trimmedName = candidate.name
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        candidate.name = trimmedName.isEmpty
            ? candidate.when.rawValue
            : try BlockValidation.cleanTokenFreeField(trimmedName, field: "rule name")
        candidate.conditions.senders = try BlockValidation.cleanTokens(Self.splitItems(sendersText), field: "senders")
        candidate.conditions.origins = try BlockValidation.cleanTokens(Self.splitItems(originsText), field: "origins")
        candidate.conditions.requester = requesterChoice.requester
        candidate.does = Self.clampDoes(doesInput)
        return candidate
    }
}

struct RulesEditorState: Equatable, Sendable {
    static let removedRuleBannerMessage = "This rule was removed. Your changes were not saved."
    static let maxDoesLength = RuleEditorDraft.maxDoesLength

    var activeDraft: RuleEditorDraft?
    var bannerMessage = ""
    var bannerIsError = false

    private struct RuleRemoved: Error {
        let latest: DoriProfile
    }

    static func defaultActionChoices(for key: DefaultRule) -> [(value: String, label: String)] {
        switch key {
        case .owner: [("notifyOnly", "Notify only"), ("reply", "Reply")]
        case .work: [("workNow", "Work now"), ("todo", "To-do until OK"), ("decline", "Decline")]
        case .app, .post, .command: []
        }
    }

    static func actionLabel(_ actionName: String) -> String {
        switch actionName {
        case "notifyOnly": "Notify only"
        case "todo": "To-do until OK"
        case "summarize": "Summarize"
        case "watch": "Watch"
        case "reply": "Reply"
        case "workNow": "Work now"
        case "decline": "Decline"
        default: actionName
        }
    }

    static func placementLabel(_ placement: DockPlacement) -> String {
        switch placement {
        case .slackDori: "Slack Dori"
        case .original: "Original conversation"
        case .newConversation: "New conversation"
        }
    }

    static func requesterLabel(_ choice: RuleRequesterChoice) -> String {
        switch choice {
        case .any: "Any"
        case .owner: "Owner"
        case .other: "Other"
        }
    }

    mutating func clearBanner() {
        bannerMessage = ""
        bannerIsError = false
    }

    private mutating func perform(
        _ change: (inout DoriProfile) throws -> Void,
        form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        do {
            try BlocksProfileStore.write(change, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            clearBanner()
            return true
        } catch let removed as RuleRemoved {
            form.adoptSavedBlocksProfile(removed.latest, baselineOwnerMention: &baselineOwnerMention)
            bannerMessage = Self.removedRuleBannerMessage
            bannerIsError = true
            return false
        } catch {
            bannerMessage = BlocksProfileStore.errorMessage(error)
            bannerIsError = true
            return false
        }
    }

    @discardableResult
    mutating func setDefaultRule(
        _ key: DefaultRule,
        enabled: Bool? = nil,
        action: String? = nil,
        placement: DockPlacement? = nil,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ try $0.setDefaultRule(key, enabled: enabled, action: action, placement: placement) },
                form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    @discardableResult
    mutating func setUserRuleEnabled(
        _ enabled: Bool,
        id: String,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ profile in
            guard let index = profile.blocks?.rules.firstIndex(where: { $0.id == id }) else {
                throw RuleRemoved(latest: profile)
            }
            profile.blocks?.rules[index].enabled = enabled
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    @discardableResult
    mutating func removeUserRule(
        id: String,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        perform({ profile in
            guard let index = profile.blocks?.rules.firstIndex(where: { $0.id == id }) else {
                throw RuleRemoved(latest: profile)
            }
            profile.blocks?.rules.remove(at: index)
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
    }

    mutating func beginAdding() {
        activeDraft = .blank()
        clearBanner()
    }

    mutating func beginEditing(_ rule: DockRule) {
        activeDraft = RuleEditorDraft(rule: rule, isNew: false)
        clearBanner()
    }

    mutating func cancelActiveDraft() {
        activeDraft = nil
    }

    @discardableResult
    mutating func commitActiveDraft(
        into form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        guard var draft = activeDraft else { return false }
        do {
            var validated = try draft.validatedRule()
            if draft.isNew {
                validated.createdAt = Date()
                try BlocksProfileStore.write({ profile in
                    if profile.blocks == nil { profile.blocks = DockBlocks() }
                    profile.blocks?.rules.append(validated)
                }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            } else if validated != draft.editorBaseline {
                let baseline = draft.editorBaseline
                try BlocksProfileStore.write({ profile in
                    guard var blocks = profile.blocks,
                          let index = blocks.rules.firstIndex(where: { $0.id == baseline.id }) else {
                        throw RuleRemoved(latest: profile)
                    }
                    blocks.rules[index] = Self.applyEdits(from: validated, since: baseline, onto: blocks.rules[index])
                    profile.blocks = blocks
                }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            }
            activeDraft = nil
            clearBanner()
            return true
        } catch let removed as RuleRemoved {
            form.adoptSavedBlocksProfile(removed.latest, baselineOwnerMention: &baselineOwnerMention)
            activeDraft = nil
            bannerMessage = Self.removedRuleBannerMessage
            bannerIsError = true
            return false
        } catch {
            draft.errorMessage = BlocksProfileStore.errorMessage(error)
            activeDraft = draft
            return false
        }
    }

    private static func applyEdits(from edited: DockRule, since baseline: DockRule, onto target: DockRule) -> DockRule {
        var result = target
        if edited.name != baseline.name { result.name = edited.name }
        if edited.enabled != baseline.enabled { result.enabled = edited.enabled }
        if edited.when != baseline.when { result.when = edited.when }
        if edited.conditions.senders != baseline.conditions.senders { result.conditions.senders = edited.conditions.senders }
        if edited.conditions.origins != baseline.conditions.origins { result.conditions.origins = edited.conditions.origins }
        if edited.conditions.requester != baseline.conditions.requester { result.conditions.requester = edited.conditions.requester }
        if edited.action != baseline.action { result.action = edited.action }
        if edited.placement != baseline.placement { result.placement = edited.placement }
        if edited.does != baseline.does { result.does = edited.does }
        return result
    }
}
