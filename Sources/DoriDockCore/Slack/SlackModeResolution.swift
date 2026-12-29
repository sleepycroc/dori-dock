import Foundation

struct SlackModeConflict: Equatable {
    let knob: String
    let choices: [String]
    let chosen: String
}

struct SlackModeResolution {
    let modes: [SlackMode]
    let replyMode: SlackOwnerReplyMode
    let lookup: SlackLookupDepth
    let handoff: SlackHandoff
    let draftNeedsOwnerOK, stayOutWhenOwnerReplied, answerOnceWhenBothMentioned: Bool
    let conflicts: [SlackModeConflict]
    let requiresOwnerResponse: Bool

    init(_ candidates: [SlackMode], via: SlackVia, channel: String) {
        let direct = channel.hasPrefix("D")
        let applicable = candidates.filter { mode in
            guard mode.enabled, mode.channels.isEmpty || mode.channels.contains(channel) else { return false }
            switch mode.situation {
            case .ownerMention: return via != .app
            case .appMention: return !direct && via != .owner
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
        let reply = choose("replyMode", [.notifyOnly, .answerAndNotify]) { $0.replyMode(for: channel) }
        replyMode = reply ?? (via == .app ? .answerAndNotify : .notifyOnly)
        lookup = choose("lookup", [.knownContext, .lookUp], \.lookup) ?? .lookUp
        handoff = choose("handoff", [.passAsIs, .firstAnalysis, .firstDraft], \.handoff) ?? .firstAnalysis
        draftNeedsOwnerOK = choose("draftNeedsOwnerOK", [true, false], \.draftNeedsOwnerOK) ?? true
        stayOutWhenOwnerReplied = choose("stayOutWhenOwnerReplied", [true, false], \.stayOutWhenOwnerReplied)
            ?? (via != .app)
        answerOnceWhenBothMentioned = choose("answerOnceWhenBothMentioned", [true, false],
                                             \.answerOnceWhenBothMentioned) ?? true
        conflicts = disagreements
        // Legacy combined mentions allow one app answer. An explicit additional restriction wins.
        requiresOwnerResponse = replyMode == .notifyOnly && (via != .both ||
            applicable.contains { !$0.builtIn && $0.replyMode(for: channel) != nil })
    }
}
