import Foundation

enum APIOutput {
    static func line(_ fields: [String: Any]) throws -> String {
        var object = fields
        object["api"] = 1
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func failure(_ error: Error, fallback: String) -> CLIResult {
        let code: String
        var message = fallback
        switch error {
        case let usage as UsageError:
            code = "usage"
            message = usage.message
        case ThreadServiceError.invalidThread(let ref):
            code = "usage"
            message = "Invalid thread reference '\(ref)'"
        case SettingsValidationError.unknownProfile, ThreadStoreError.missingThread:
            code = "not_found"
        case is InboundError, is OmoError:
            code = "delivery"
        default: code = "internal"
        }
        let output: String
        do { output = try line(["error": ["code": code, "message": message]]) }
        catch { output = #"{"api":1,"error":{"code":"internal","message":"Cannot encode error"}}"# }
        return CLIResult(exitCode: code == "usage" ? 64 : 1, stdout: "", stderr: output)
    }

    private static func timestamp(_ date: Date) -> String {
        date.ISO8601Format(.init(includingFractionalSeconds: true))
    }

    static func thread(_ thread: DockThread) -> [String: Any] {
        [
            "id": thread.id, "title": thread.title as Any, "displayTitle": thread.displayTitle,
            "status": thread.status.rawValue, "createdAt": timestamp(thread.createdAt),
            "updatedAt": timestamp(thread.updatedAt), "finishedAt": thread.finishedAt.map(timestamp) as Any,
            "lastSeenAt": thread.lastSeenAt.map(timestamp) as Any, "laneKey": thread.lane?.laneKey as Any,
            "laneStatus": thread.lane?.laneStatus as Any, "unseenDone": thread.hasUnseenFinish,
        ]
    }

    static func message(_ message: DockMessage, directory: URL) -> [String: Any] {
        let prefix = directory.absoluteURL.path + "/"
        let parts = MessageFiles.segments(in: message.text, home: NSHomeDirectory()) { path in
            if MessageFiles.isRegularFile(path) { return true }
            guard path.hasPrefix(prefix) else { return false }
            let components = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
            guard components.count == 2, UUID(uuidString: String(components[0])) != nil,
                  !["", ".", ".."].contains(String(components[1])) else { return false }
            // Longest-path probing must not turn prose after a missing inline token into its name.
            return !components[1].contains(where: \.isWhitespace)
                || message.text.split(whereSeparator: \.isNewline).contains { $0 == path }
                || ["<", "\"", "'", "`"].contains { message.text.contains($0 + path + ($0 == "<" ? ">" : $0)) }
        }
        let segments = parts.map { part -> [String: Any] in
            switch part {
            case .text(let value): return ["type": "text", "text": value]
            case .file(let file):
                return ["type": "file", "path": file.path, "exists": MessageFiles.isRegularFile(file.path)]
            }
        }
        return [
            "id": message.id, "role": message.role.rawValue, "text": message.text,
            "source": message.source.rawValue, "createdAt": timestamp(message.createdAt),
            "laneKey": message.laneKey as Any, "evidence": message.evidence, "segments": segments,
        ]
    }
}
