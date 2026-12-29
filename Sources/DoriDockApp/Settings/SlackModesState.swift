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
    /// The pending activation record the form showed when the editor opened.
    let seenActivationID: String?
    private let initialChannelsText: String
    private let initialChannelOverridesText: String
    var mode: SlackMode
    var channelsText: String
    var channelOverridesText: String
    var errorMessage = ""

    var id: String { mode.id }

    init(mode: SlackMode, isNew: Bool, seenActivationID: String? = nil) {
        let formattedChannels = mode.channels.joined(separator: ", ")
        let formattedOverrides = Self.formatChannelOverrides(mode.channelReplyModes)
        self.isNew = isNew
        self.editorBaseline = mode
        self.seenActivationID = seenActivationID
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

struct SlackModesEditorState: Equatable, Sendable {
    static let importedConfirmationNote = "Imported mode stays off until you review it and turn it on."
    static let removedModeBannerMessage = "This mode was removed. Your changes were not saved."

    var activeDraft: SlackModeEditorDraft?
    var pendingDeleteMode: SlackMode?
    var bannerMessage = ""
    var bannerIsError = false

    static func situationLabel(_ situation: SlackMode.Situation) -> String {
        switch situation {
        case .ownerMention: "Owner mention"
        case .appMention: "App mention"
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

    /// Toggles a mode on or off in Settings as a single-field mutation onto the current mode.
    /// Turning on a disabled imported mode in Settings is the owner's confirmation, clearing `imported`
    /// and recording the exact seen activation record ID.
    mutating func setModeEnabled(_ enabled: Bool, id: String, in form: inout ProfileForm) {
        guard let index = form.slack?.modes.firstIndex(where: { $0.id == id }) else { return }
        let wasDisabledImport = form.slack?.modes[index].imported == true && form.slack?.modes[index].enabled == false
        form.slack?.modes[index].enabled = enabled
        if enabled && wasDisabledImport {
            form.slack?.modes[index].imported = false
            form.recordLocalImportActivation(modeID: id, seenRecordID: form.pendingActivationID(forMode: id))
        } else if !enabled && form.withdrawLocalImportActivation(modeID: id) {
            form.slack?.modes[index].imported = true
        }
        clearBanner()
    }

    mutating func beginEditing(_ mode: SlackMode, in form: ProfileForm) {
        activeDraft = SlackModeEditorDraft(
            mode: mode,
            isNew: false,
            seenActivationID: form.pendingActivationID(forMode: mode.id)
        )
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

    /// Adds a mode from a core template immediately into the form with a fresh unique ID.
    @discardableResult
    mutating func addFromTemplate(_ template: SlackMode, into form: inout ProfileForm) -> SlackMode? {
        guard form.slack != nil else { return nil }
        var copy = template
        copy.id = UUID().uuidString.lowercased()
        copy.builtIn = false
        copy.imported = false
        copy.enabled = true
        form.slack?.modes.append(copy)
        clearBanner()
        return copy
    }

    @discardableResult
    mutating func commitActiveDraft(into form: inout ProfileForm) -> Bool {
        guard var draft = activeDraft else { return false }
        do {
            let validated = try draft.validatedMode()
            if draft.isNew {
                if let existing = form.slack?.modes,
                   existing.contains(where: { $0.id == validated.id }) {
                    throw SettingsValidationError.invalidSlackMode
                }
                form.slack?.modes.append(validated)
                activeDraft = nil
                clearBanner()
                return true
            }

            if validated.builtIn {
                guard let current = form.slack?.ownerMode else { return false }
                let updated = ProfileForm.applyEditableFieldDiffs(
                    from: validated,
                    against: draft.editorBaseline,
                    onto: current
                )
                try updated.validate()
                form.slack?.ownerMode = updated
                activeDraft = nil
                clearBanner()
                return true
            }

            guard let index = form.slack?.modes.firstIndex(where: { $0.id == draft.editorBaseline.id && !$0.builtIn }),
                  let current = form.slack?.modes[index] else {
                activeDraft = nil
                bannerMessage = Self.removedModeBannerMessage
                bannerIsError = true
                return false
            }

            let toggledEnabled = validated.enabled != draft.editorBaseline.enabled
            let toggledEnabledOn = toggledEnabled && validated.enabled
            let wasDisabledImport = current.imported && !current.enabled
            var updated = ProfileForm.applyEditableFieldDiffs(
                from: validated,
                against: draft.editorBaseline,
                onto: current
            )
            if toggledEnabledOn && wasDisabledImport {
                updated.imported = false
            }
            try updated.validate()
            if toggledEnabled && !validated.enabled && form.withdrawLocalImportActivation(modeID: updated.id) {
                updated.imported = true
            }
            form.slack?.modes[index] = updated
            if toggledEnabledOn && wasDisabledImport {
                form.recordLocalImportActivation(modeID: updated.id, seenRecordID: draft.seenActivationID)
            }
            activeDraft = nil
            clearBanner()
            return true
        } catch {
            draft.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            activeDraft = draft
            return false
        }
    }

    mutating func cancelActiveDraft() {
        activeDraft = nil
    }

    mutating func requestDelete(_ mode: SlackMode) {
        guard !mode.builtIn else { return }
        pendingDeleteMode = mode
    }

    @discardableResult
    mutating func confirmDelete(from form: inout ProfileForm) -> Bool {
        guard let target = pendingDeleteMode, !target.builtIn else {
            pendingDeleteMode = nil
            return false
        }
        form.slack?.modes.removeAll { $0.id == target.id && !$0.builtIn }
        pendingDeleteMode = nil
        clearBanner()
        return true
    }

    @discardableResult
    mutating func deleteMode(id: String, from form: inout ProfileForm) -> Bool {
        guard let mode = form.slack?.modes.first(where: { $0.id == id }), !mode.builtIn else {
            return false
        }
        form.slack?.modes.removeAll { $0.id == id && !$0.builtIn }
        if pendingDeleteMode?.id == id { pendingDeleteMode = nil }
        clearBanner()
        return true
    }

    @MainActor
    @discardableResult
    mutating func importMode(using io: SlackModesPanelIO, into form: inout ProfileForm) -> SlackMode? {
        guard form.slack != nil else { return nil }
        do {
            guard let data = try io.chooseImportData() else { return nil }
            let imported = try SlackMode.imported(from: data)
            form.slack?.modes.append(imported)
            bannerMessage = "Imported \"\(imported.name)\". Review it and turn it on when ready."
            bannerIsError = false
            return imported
        } catch {
            bannerMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            bannerIsError = true
            return nil
        }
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
            bannerMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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
