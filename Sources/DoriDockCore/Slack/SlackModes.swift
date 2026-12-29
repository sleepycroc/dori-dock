import Foundation

public struct SlackMode: Codable, Hashable, Sendable, Identifiable {
    public enum Situation: String, Codable, CaseIterable, Sendable {
        case ownerMention, appMention, threadFollowUp, directMessage, anySlack
    }

    public var id = UUID().uuidString.lowercased()
    public var name = ""
    public var situation: Situation = .ownerMention
    public var when = ""
    public var does = ""
    public var enabled = true
    public var builtIn = false
    public var imported = false
    public var channels: [String] = []
    public var replyMode: SlackOwnerReplyMode?
    public var channelReplyModes: [String: SlackOwnerReplyMode]?
    public var lookup: SlackLookupDepth?
    public var handoff: SlackHandoff?
    public var draftNeedsOwnerOK: Bool?
    public var stayOutWhenOwnerReplied: Bool?
    public var answerOnceWhenBothMentioned: Bool?

    public init() {}

    public static let ownerDefault: SlackMode = {
        var mode = SlackMode()
        mode.id = "owner-mention-default"
        mode.name = "Owner mention default"
        mode.builtIn = true
        mode.when = "Someone mentions the owner in Slack."
        mode.replyMode = .notifyOnly
        mode.channelReplyModes = [:]
        mode.lookup = .lookUp
        mode.handoff = .firstAnalysis
        mode.draftNeedsOwnerOK = true
        mode.stayOutWhenOwnerReplied = true
        mode.answerOnceWhenBothMentioned = true
        return mode
    }()

    public func validate() throws {
        guard ![id, name, when, does].contains(where: SlackContent.containsToken) else {
            throw SettingsValidationError.slackTokenInRules
        }
        guard when.count <= 2000, does.count <= 2000 else { throw SettingsValidationError.slackRulesTooLong }
        guard id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,63}/) != nil,
              name.count <= 100, !name.allSatisfy(\.isWhitespace), !name.contains(where: \.isNewline),
              !when.allSatisfy(\.isWhitespace),
              builtIn == (id == Self.ownerDefault.id),
              !builtIn || (situation == .ownerMention && !imported) else {
            throw SettingsValidationError.invalidSlackMode
        }
        guard channels.allSatisfy(SlackSettings.isChannelID),
              (channelReplyModes ?? [:]).keys.allSatisfy(SlackSettings.isChannelID) else {
            throw SettingsValidationError.invalidSlackChannel
        }
    }

    func replyMode(for channel: String) -> SlackOwnerReplyMode? {
        channelReplyModes?[channel] ?? replyMode
    }
}

// Decode the old behavior separately so the receive scope never writes it back.
struct LegacyMentionBehavior: Codable {
    let replyMode: SlackOwnerReplyMode?
    let channelReplyModes: [String: SlackOwnerReplyMode]?
    let lookup: SlackLookupDepth?
    let handoff: SlackHandoff?
    let draftNeedsOwnerOK, stayOutWhenOwnerReplied, answerOnceWhenBothMentioned: Bool?
    let rules: String?

    init(_ mode: SlackMode) {
        replyMode = mode.replyMode
        channelReplyModes = mode.channelReplyModes
        lookup = mode.lookup
        handoff = mode.handoff
        draftNeedsOwnerOK = mode.draftNeedsOwnerOK
        stayOutWhenOwnerReplied = mode.stayOutWhenOwnerReplied
        answerOnceWhenBothMentioned = mode.answerOnceWhenBothMentioned
        rules = SlackContent.redacted(mode.does)
    }

    var mode: SlackMode {
        var value = SlackMode.ownerDefault
        value.replyMode = replyMode ?? value.replyMode
        value.channelReplyModes = channelReplyModes?.filter { SlackSettings.isChannelID($0.key) } ?? [:]
        value.lookup = lookup ?? value.lookup
        value.handoff = handoff ?? value.handoff
        value.draftNeedsOwnerOK = draftNeedsOwnerOK ?? value.draftNeedsOwnerOK
        value.stayOutWhenOwnerReplied = stayOutWhenOwnerReplied ?? value.stayOutWhenOwnerReplied
        value.answerOnceWhenBothMentioned = answerOnceWhenBothMentioned ?? value.answerOnceWhenBothMentioned
        if let rules, rules.count <= 2000, !SlackContent.containsToken(rules) { value.does = rules }
        return value
    }
}

// Isolate malformed entries, not the entire settings file. Imports use strict decoding instead.
struct SavedMode: Decodable {
    let mode: SlackMode?

    init(from decoder: Decoder) throws {
        guard var value = try? SlackMode(from: decoder) else { mode = nil; return }
        if value.builtIn, SlackContent.containsToken(value.does) || value.does.count > 2000 {
            value.does = ""
        }
        mode = (try? value.validate()) == nil ? nil : value
    }
}

extension SlackSettings {
    static func isChannelID(_ id: String) -> Bool {
        id.wholeMatch(of: /[CG][A-Z0-9]+/) != nil
    }

    public var ownerMode: SlackMode {
        get { modes.first(where: \.builtIn) ?? .ownerDefault }
        set {
            if let index = modes.firstIndex(where: \.builtIn) { modes[index] = newValue }
            else { modes.insert(newValue, at: 0) }
        }
    }

    /// The owner turning on a disabled import in Settings confirms it: the mode stops being imported and its own
    /// pending activation records are consumed. Turning a mode off keeps every pending record.
    public mutating func setMode(_ id: String, enabled: Bool) {
        guard let index = modes.firstIndex(where: { $0.id == id }) else { return }
        let mode = modes[index]
        if enabled, !mode.enabled, mode.imported, !mode.builtIn {
            modes[index].imported = false
            pendingModes.removeAll { $0.activation && $0.mode.id == id }
        }
        modes[index].enabled = enabled
    }

    func validateModes() throws {
        guard modes.contains(where: \.builtIn), Set(modes.map(\.id)).count == modes.count else {
            throw SettingsValidationError.invalidSlackMode
        }
        for mode in modes { try mode.validate() }
    }
}
