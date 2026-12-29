import Foundation

struct SlackModeConflict: Equatable {
    let knob: String
    let choices: [String]
    let chosen: String
}

struct SlackModeResolution {
    let modes: [SlackMode]
    let replyMode: SlackOwnerReplyMode?
    let lookup: SlackLookupDepth?
    let handoff: SlackHandoff?
    let draftNeedsOwnerOK, stayOut, answerOnceWhenBothMentioned: Bool?
    var stayOutWhenOwnerReplied: Bool { stayOut == true }
    let conflicts: [SlackModeConflict]
    let requiresOwnerResponse: Bool

    init(_ candidates: [SlackMode], via: SlackVia, channel: String) {
        let direct = channel.hasPrefix("D")
        let applicable = candidates.filter { mode in
            guard mode.enabled, mode.channels.isEmpty || mode.channels.contains(channel) else { return false }
            switch mode.situation {
            case .ownerMention: return via == .owner || via == .both
            case .appMention: return !direct && (via == .app || via == .both)
            case .threadFollowUp: return via == .followUp
            case .directMessage: return direct
            case .anySlack: return true
            }
        }
        modes = applicable
        var disagreements: [SlackModeConflict] = []
        func choose<T: Equatable>(_ knob: String, _ order: [T], _ read: (SlackMode) -> T?) -> T? {
            let votes = applicable.compactMap { mode in read(mode).map { (mode.name, $0) } }
            guard let winner = order.first(where: { candidate in votes.contains { $0.1 == candidate } }) else {
                return nil
            }
            if votes.contains(where: { $0.1 != winner }) {
                disagreements.append(.init(knob: knob, choices: votes.map { "\($0.0)=\($0.1)" },
                                            chosen: String(describing: winner)))
            }
            return winner
        }
        // Resolve each mode's channel override before comparing it with other modes' defaults.
        let defaults: SlackMode? = via == .app ? nil : .ownerDefault
        replyMode = choose("replyMode", [.notifyOnly, .answerAndNotify]) { $0.replyMode(for: channel) }
            ?? defaults?.replyMode
        lookup = choose("lookup", [.knownContext, .lookUp], \.lookup) ?? defaults?.lookup
        handoff = choose("handoff", [.passAsIs, .firstAnalysis, .firstDraft], \.handoff) ?? defaults?.handoff
        draftNeedsOwnerOK = choose("draftNeedsOwnerOK", [true, false], \.draftNeedsOwnerOK) ?? defaults?.draftNeedsOwnerOK
        stayOut = via == .followUp ? true : choose("stayOutWhenOwnerReplied", [true, false], \.stayOutWhenOwnerReplied)
            ?? defaults?.stayOutWhenOwnerReplied
        answerOnceWhenBothMentioned = choose("answerOnceWhenBothMentioned", [true, false],
                                             \.answerOnceWhenBothMentioned) ?? defaults?.answerOnceWhenBothMentioned
        conflicts = disagreements
        // Legacy combined mentions allow one app answer. An explicit additional restriction wins.
        requiresOwnerResponse = replyMode == .notifyOnly && (via != .both ||
            applicable.contains { !$0.builtIn && $0.replyMode(for: channel) != nil })
    }
}
