import Foundation

extension SlackMode {
    public static let templates: [SlackMode] = {
        var notify = SlackMode()
        notify.id = "notify-only"
        notify.name = "Notify only"
        notify.when = "Someone mentions the owner."
        notify.does = "Pass the question to the owner unchanged and wait for permission to answer."
        notify.replyMode = .notifyOnly
        notify.handoff = .passAsIs

        var answer = SlackMode()
        answer.id = "answer-directly"
        answer.name = "Answer directly"
        answer.when = "Someone asks the owner a question."
        answer.does = "Check accessible sources, answer from verified facts, and tell the owner."
        answer.replyMode = .answerAndNotify
        answer.lookup = .lookUp

        var analyze = SlackMode()
        analyze.id = "analyze-then-hand-off"
        analyze.name = "Analyze then hand off"
        analyze.when = "Someone asks the owner for help."
        analyze.does = "Include a short initial analysis when notifying the owner. Wait before answering."
        analyze.replyMode = .notifyOnly
        analyze.handoff = .firstAnalysis
        return [notify, answer, analyze]
    }()

    public func exported() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ModeFile(doriDockMode: 1, mode: Document(self)))
    }

    public static func imported(from data: Data) throws -> SlackMode {
        let file: ModeFile
        do { file = try JSONDecoder().decode(ModeFile.self, from: data) }
        catch { throw SettingsValidationError.invalidSlackMode }
        guard file.doriDockMode == 1 else { throw SettingsValidationError.invalidSlackMode }
        var mode = file.mode.value
        mode.imported = true
        mode.enabled = false
        try mode.validate()
        return mode
    }

    private struct ModeFile: Codable {
        let doriDockMode: Int
        let mode: Document
    }

    // Only portable fields cross the profile boundary, even if a file supplies local metadata.
    private struct Document: Codable {
        let name, when, does: String
        let situation: Situation
        let channels: [String]?
        let replyMode: SlackOwnerReplyMode?
        let channelReplyModes: [String: SlackOwnerReplyMode]?
        let lookup: SlackLookupDepth?
        let handoff: SlackHandoff?
        let draftNeedsOwnerOK, stayOutWhenOwnerReplied, answerOnceWhenBothMentioned: Bool?

        init(_ mode: SlackMode) {
            name = mode.name
            when = mode.when
            does = mode.does
            situation = mode.situation
            channels = mode.channels
            replyMode = mode.replyMode
            channelReplyModes = mode.channelReplyModes
            lookup = mode.lookup
            handoff = mode.handoff
            draftNeedsOwnerOK = mode.draftNeedsOwnerOK
            stayOutWhenOwnerReplied = mode.stayOutWhenOwnerReplied
            answerOnceWhenBothMentioned = mode.answerOnceWhenBothMentioned
        }

        var value: SlackMode {
            var mode = SlackMode()
            mode.name = name
            mode.when = when
            mode.does = does
            mode.situation = situation
            mode.channels = channels ?? []
            mode.replyMode = replyMode
            mode.channelReplyModes = channelReplyModes
            mode.lookup = lookup
            mode.handoff = handoff
            mode.draftNeedsOwnerOK = draftNeedsOwnerOK
            mode.stayOutWhenOwnerReplied = stayOutWhenOwnerReplied
            mode.answerOnceWhenBothMentioned = answerOnceWhenBothMentioned
            return mode
        }
    }
}
