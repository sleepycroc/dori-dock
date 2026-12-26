import Foundation

struct APISend {
    let id: String
    let thread: String?
    let source: InputSource
    let text: String
    let attachments: [PendingAttachment]

    func send(using service: ThreadService) throws -> DockThread {
        guard !text.contains(MessageDraft.marker) else { throw UsageError(message: "Use {attach:N} for attachments") }
        var ordered: [PendingAttachment] = []
        var used = Set<Int>()
        var draft = try text.replacing(/\{attach:([0-9]+)\}/) { match in
            guard let number = Int(match.1), number > 0, number <= attachments.count else {
                throw UsageError(message: "No --attach for \(match.0)")
            }
            used.insert(number - 1)
            ordered.append(attachments[number - 1])
            return MessageDraft.marker
        }
        for index in attachments.indices where !used.contains(index) {
            if !used.isEmpty { draft += "\n" + MessageDraft.marker }
            ordered.append(attachments[index])
        }
        let target = try service.send(text: draft, source: source, threadId: thread, rawInput: text,
                                      attachments: ordered, messageId: id)
        return try service.requireThread(target)
    }
}
