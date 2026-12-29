import AppKit
import DoriDockCore
import Foundation
import UniformTypeIdentifiers

enum SlackOptionalKnobChoice<Value: Hashable & Sendable>: Hashable, Sendable {
    case notSet
    case value(Value)

    init(_ value: Value?) {
        if let value { self = .value(value) }
        else { self = .notSet }
    }

    var unwrapped: Value? {
        switch self {
        case .notSet: nil
        case .value(let value): value
        }
    }
}

@MainActor
struct SlackModesPanelIO {
    var chooseImportData: @MainActor () throws -> Data?
    var saveExportData: @MainActor (_ data: Data, _ suggestedFilename: String) throws -> Bool

    static let live = SlackModesPanelIO(
        chooseImportData: {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.json]
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            return try Data(contentsOf: url)
        },
        saveExportData: { data, suggestedFilename in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = suggestedFilename
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            try data.write(to: url, options: .atomic)
            return true
        }
    )
}

struct SlackModeEditorDraft: Identifiable, Equatable, Sendable {
    let isNew: Bool
    /// The mode as it was when the editor opened; Done applies only fields changed against it.
    let editorBaseline: SlackMode
    private let initialChannelsText: String
    private let initialChannelOverridesText: String
    var mode: SlackMode
    var channelsText: String
    var channelOverridesText: String
    var errorMessage = ""

    var id: String { mode.id }

    init(mode: SlackMode, isNew: Bool) {
        let formattedChannels = mode.channels.joined(separator: ", ")
        let formattedOverrides = Self.formatChannelOverrides(mode.channelReplyModes)
        self.isNew = isNew
        self.editorBaseline = mode
        self.initialChannelsText = formattedChannels
        self.initialChannelOverridesText = formattedOverrides
        self.mode = mode
        self.channelsText = formattedChannels
        self.channelOverridesText = formattedOverrides
    }

    static func parseChannelIDs(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split { $0.isWhitespace || $0 == "," }
            .map(String.init)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func formatChannelOverrides(_ overrides: [String: SlackOwnerReplyMode]?) -> String {
        guard let overrides, !overrides.isEmpty else { return "" }
        return overrides
            .sorted { $0.key < $1.key }
            .map { channel, reply in
                let short = reply == .notifyOnly ? "notify" : "answer"
                return "\(channel)=\(short)"
            }
            .joined(separator: ", ")
    }

    static func parseChannelOverrides(_ text: String) throws -> [String: SlackOwnerReplyMode] {
        var result: [String: SlackOwnerReplyMode] = [:]
        for rawEntry in text.split(whereSeparator: { $0 == "," || $0.isNewline }) {
            let trimmed = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                throw SettingsValidationError.invalidSlackMode
            }
            let channel = parts[0].trimmingCharacters(in: .whitespaces)
            let valueText = parts[1].trimmingCharacters(in: .whitespaces)
            guard SlackSettings.isValidChannelIDForUI(channel) else {
                throw SettingsValidationError.invalidSlackChannel
            }
            switch valueText {
            case "notify", "notifyOnly":
                result[channel] = .notifyOnly
            case "answer", "answerAndNotify":
                result[channel] = .answerAndNotify
            case "default":
                result[channel] = nil
            default:
                throw SettingsValidationError.invalidSlackMode
            }
        }
        return result
    }

    var nameValidationError: String? {
        let trimmed = mode.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter a mode name." }
        if trimmed.count > 100 { return "Limit mode name to 100 characters." }
        var probe = SlackMode.ownerDefault
        probe.does = trimmed
        do { try probe.validate() }
        catch SettingsValidationError.slackTokenInRules {
            return SettingsValidationError.slackTokenInRules.description
        } catch {}
        return nil
    }

    var whenValidationError: String? {
        if mode.when.allSatisfy(\.isWhitespace) { return "Describe when this mode applies." }
        if mode.when.count > 2000 { return SettingsValidationError.slackRulesTooLong.description }
        var probe = SlackMode.ownerDefault
        probe.when = mode.when
        do { try probe.validate() }
        catch SettingsValidationError.slackTokenInRules {
            return SettingsValidationError.slackTokenInRules.description
        } catch {}
        return nil
    }

    var doesValidationError: String? {
        if mode.does.count > 2000 { return SettingsValidationError.slackRulesTooLong.description }
        var probe = SlackMode.ownerDefault
        probe.does = mode.does
        do { try probe.validate() }
        catch SettingsValidationError.slackTokenInRules {
            return SettingsValidationError.slackTokenInRules.description
        } catch {}
        return nil
    }

    var channelsValidationError: String? {
        guard !mode.builtIn else { return nil }
        let ids = Self.parseChannelIDs(channelsText)
        guard ids.allSatisfy(SlackSettings.isValidChannelIDForUI) else {
            return SettingsValidationError.invalidSlackChannel.description
        }
        return nil
    }

    var channelOverridesValidationError: String? {
        guard !mode.builtIn else { return nil }
        do {
            _ = try Self.parseChannelOverrides(channelOverridesText)
            return nil
        } catch SettingsValidationError.invalidSlackChannel {
            return SettingsValidationError.invalidSlackChannel.description
        } catch {
            return "Use CHANNEL_ID=notify or CHANNEL_ID=answer."
        }
    }

    mutating func validatedMode() throws -> SlackMode {
        var candidate = mode
        if isNew || candidate.name != editorBaseline.name {
            candidate.name = candidate.name
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        if candidate.builtIn {
            candidate.id = SlackMode.ownerDefault.id
            candidate.situation = .ownerMention
            candidate.imported = false
        } else {
            if isNew || channelsText != initialChannelsText {
                candidate.channels = Self.parseChannelIDs(channelsText)
            }
            if isNew || channelOverridesText != initialChannelOverridesText {
                let parsedOverrides = try Self.parseChannelOverrides(channelOverridesText)
                candidate.channelReplyModes = parsedOverrides.isEmpty ? nil : parsedOverrides
            }
        }
        try candidate.validate()
        return candidate
    }
}

/// Writes a saved profile through `SettingsStore.update(id:transform:)`, which loads the latest settings,
/// transforms, validates and persists them under the data-root lock.
struct SlackModesStore {
    let profileId: String
    let updateProfile: (_ id: String, _ transform: (DoriProfile) throws -> DoriProfile) throws -> DoriProfile

    init(
        profileId: String,
        updateProfile: @escaping (_ id: String, _ transform: (DoriProfile) throws -> DoriProfile) throws -> DoriProfile
    ) {
        self.profileId = profileId
        self.updateProfile = updateProfile
    }

    init(profileId: String, settingsStore: SettingsStore) {
        self.init(profileId: profileId) { id, transform in
            try settingsStore.update(id: id, transform: transform)
        }
    }
}

/// Each action on a saved profile's modes writes at once onto the latest saved modes; the form only shows them.
/// A profile not saved yet has nothing on disk, so its actions edit the form and Save writes them with the profile.
struct SlackModesEditorState: Equatable, Sendable {
    static let importedConfirmationNote = "Imported mode stays off until you review it and turn it on."
    static let removedModeBannerMessage = "This mode was removed. Your changes were not saved."
    static let slackNotSavedMessage = "Save the profile to manage modes."

    var activeDraft: SlackModeEditorDraft?
    var pendingDeleteMode: SlackMode?
    var bannerMessage = ""
    var bannerIsError = false

    private struct ModeRemoved: Error {
        let latest: SlackSettings
    }

    private struct SlackNotSaved: LocalizedError {
        var errorDescription: String? { SlackModesEditorState.slackNotSavedMessage }
    }

    static func situationLabel(_ situation: SlackMode.Situation) -> String {
        switch situation {
        case .ownerMention: "Owner mention"
        case .appMention: "App mention"
        case .threadFollowUp: "Thread follow-up"
        case .directMessage: "Direct message"
        case .anySlack: "Any Slack message"
        }
    }

    static func suggestedExportFilename(for mode: SlackMode) -> String {
        let slug = mode.name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return (slug.isEmpty ? mode.id : slug) + ".json"
    }

    mutating func clearBanner() {
        bannerMessage = ""
        bannerIsError = false
    }

    /// Applies `change` to the latest saved Slack settings and shows the saved modes, or to the form for a new
    /// profile. A thrown error writes nothing.
    private static func write(
        _ change: (inout SlackSettings) throws -> Void,
        form: inout ProfileForm,
        store: SlackModesStore?
    ) throws {
        guard let store else {
            guard var slack = form.slack else { return }
            try change(&slack)
            for mode in slack.modes { try mode.validate() }
            form.slack = slack
            return
        }
        let saved = try store.updateProfile(store.profileId) { latest in
            guard var slack = latest.slack else { throw SlackNotSaved() }
            try change(&slack)
            var updated = latest
            updated.slack = slack
            return updated
        }
        if let slack = saved.slack { form.adoptSavedModes(from: slack) }
    }

    private static func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private mutating func perform(
        _ change: (inout SlackSettings) throws -> Void,
        form: inout ProfileForm,
        store: SlackModesStore?
    ) -> Bool {
        do {
            try Self.write(change, form: &form, store: store)
            clearBanner()
            return true
        } catch let removed as ModeRemoved {
            form.adoptSavedModes(from: removed.latest)
            bannerMessage = Self.removedModeBannerMessage
            bannerIsError = true
        } catch {
            bannerMessage = Self.errorMessage(error)
            bannerIsError = true
        }
        return false
    }

    private static func requireMode(_ id: String, in slack: SlackSettings) throws -> Int {
        guard let index = slack.modes.firstIndex(where: { $0.id == id }) else { throw ModeRemoved(latest: slack) }
        return index
    }

    @discardableResult
    mutating func setModeEnabled(
        _ enabled: Bool, id: String, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ slack in
            _ = try Self.requireMode(id, in: slack)
            slack.setMode(id, enabled: enabled)
        }, form: &form, store: store)
    }

    mutating func beginEditing(_ mode: SlackMode) {
        activeDraft = SlackModeEditorDraft(mode: mode, isNew: false)
        clearBanner()
    }

    mutating func beginAddingBlank() {
        var mode = SlackMode()
        mode.name = "New mode"
        mode.situation = .ownerMention
        mode.when = "Someone mentions the owner in Slack."
        mode.does = ""
        activeDraft = SlackModeEditorDraft(mode: mode, isNew: true)
        clearBanner()
    }

    /// Adds a mode from a core template with a fresh unique ID.
    @discardableResult
    mutating func addFromTemplate(
        _ template: SlackMode, into form: inout ProfileForm, store: SlackModesStore?
    ) -> SlackMode? {
        var copy = template
        copy.id = UUID().uuidString.lowercased()
        copy.builtIn = false
        copy.imported = false
        copy.enabled = true
        return perform({ $0.modes.append(copy) }, form: &form, store: store) ? copy : nil
    }

    /// Applies onto the latest mode only the fields edited since the editor opened. Done without edits writes nothing.
    @discardableResult
    mutating func commitActiveDraft(into form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        guard var draft = activeDraft else { return false }
        do {
            let validated = try draft.validatedMode()
            if draft.isNew {
                try Self.write({ slack in
                    guard !slack.modes.contains(where: { $0.id == validated.id }) else {
                        throw SettingsValidationError.invalidSlackMode
                    }
                    slack.modes.append(validated)
                }, form: &form, store: store)
            } else if validated != draft.editorBaseline {
                let baseline = draft.editorBaseline
                try Self.write({ slack in
                    let index = try Self.requireMode(baseline.id, in: slack)
                    slack.modes[index] = Self.applyEdits(from: validated, since: baseline, onto: slack.modes[index])
                    if validated.enabled != baseline.enabled { slack.setMode(baseline.id, enabled: validated.enabled) }
                }, form: &form, store: store)
            }
            activeDraft = nil
            clearBanner()
            return true
        } catch let removed as ModeRemoved {
            form.adoptSavedModes(from: removed.latest)
            activeDraft = nil
            bannerMessage = Self.removedModeBannerMessage
            bannerIsError = true
            return false
        } catch {
            draft.errorMessage = Self.errorMessage(error)
            activeDraft = draft
            return false
        }
    }

    /// Copies every editable field except `enabled`, which `SlackSettings.setMode` applies, that differs between
    /// `edited` and `baseline` onto `target`. The channel filter and per-channel replies merge per channel, so an
    /// edit to one channel keeps the latest value of every other channel.
    private static func applyEdits(from edited: SlackMode, since baseline: SlackMode, onto target: SlackMode) -> SlackMode {
        var result = target
        func apply<Value: Equatable>(_ keyPath: WritableKeyPath<SlackMode, Value>) {
            if edited[keyPath: keyPath] != baseline[keyPath: keyPath] {
                result[keyPath: keyPath] = edited[keyPath: keyPath]
            }
        }
        apply(\.name)
        apply(\.situation)
        apply(\.when)
        apply(\.does)
        let removedChannels = Set(baseline.channels).subtracting(edited.channels)
        let addedChannels = edited.channels.filter { !baseline.channels.contains($0) && !target.channels.contains($0) }
        result.channels = target.channels.filter { !removedChannels.contains($0) } + addedChannels
        let editedReplies = edited.channelReplyModes ?? [:]
        let baselineReplies = baseline.channelReplyModes ?? [:]
        let changedReplyChannels = Set(editedReplies.keys).union(baselineReplies.keys)
            .filter { editedReplies[$0] != baselineReplies[$0] }
        if !changedReplyChannels.isEmpty {
            var replies = target.channelReplyModes ?? [:]
            for channel in changedReplyChannels { replies[channel] = editedReplies[channel] }
            result.channelReplyModes = replies.isEmpty ? nil : replies
        }
        apply(\.replyMode)
        apply(\.lookup)
        apply(\.handoff)
        apply(\.draftNeedsOwnerOK)
        apply(\.stayOutWhenOwnerReplied)
        apply(\.answerOnceWhenBothMentioned)
        return result
    }

    mutating func cancelActiveDraft() {
        activeDraft = nil
    }

    mutating func requestDelete(_ mode: SlackMode) {
        guard !mode.builtIn else { return }
        pendingDeleteMode = mode
    }

    @discardableResult
    mutating func confirmDelete(from form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        guard let target = pendingDeleteMode, !target.builtIn else {
            pendingDeleteMode = nil
            return false
        }
        pendingDeleteMode = nil
        return perform({ slack in
            _ = try Self.requireMode(target.id, in: slack)
            slack.modes.removeAll { $0.id == target.id && !$0.builtIn }
        }, form: &form, store: store)
    }

    @MainActor
    @discardableResult
    mutating func importMode(
        using io: SlackModesPanelIO, into form: inout ProfileForm, store: SlackModesStore?
    ) -> SlackMode? {
        let imported: SlackMode
        do {
            guard let data = try io.chooseImportData() else { return nil }
            imported = try SlackMode.imported(from: data)
        } catch {
            bannerMessage = Self.errorMessage(error)
            bannerIsError = true
            return nil
        }
        guard perform({ $0.modes.append(imported) }, form: &form, store: store) else { return nil }
        bannerMessage = "Imported \"\(imported.name)\". Review it and turn it on when ready."
        return imported
    }

    @MainActor
    @discardableResult
    mutating func exportMode(_ mode: SlackMode, using io: SlackModesPanelIO) -> Bool {
        do {
            let data = try mode.exported()
            let saved = try io.saveExportData(data, Self.suggestedExportFilename(for: mode))
            if saved {
                bannerMessage = "Exported \"\(mode.name)\"."
                bannerIsError = false
            }
            return saved
        } catch {
            bannerMessage = Self.errorMessage(error)
            bannerIsError = true
            return false
        }
    }
}

private extension SlackSettings {
    static func isValidChannelIDForUI(_ id: String) -> Bool {
        id.wholeMatch(of: /[CG][A-Z0-9]+/) != nil
    }
}
