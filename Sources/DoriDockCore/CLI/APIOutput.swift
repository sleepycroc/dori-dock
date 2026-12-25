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

    struct Copies {
        private let prefix: String
        private let byFolder: [String: [String]]

        init(paths: DockPaths, profileId: String) throws {
            prefix = paths.attachmentsDirectory(profileId).absoluteURL.path + "/"
            let indexed = try AttachmentStore(paths: paths, profileId: profileId).indexedPaths()
            byFolder = Dictionary(grouping: indexed) { ($0 as NSString).deletingLastPathComponent }
        }

        func split(_ text: String) -> [[String: Any]] {
            var result: [[String: Any]] = []
            var start = text.startIndex
            var search = start
            while let match = text.range(of: prefix, options: .literal, range: search..<text.endIndex) {
                search = text.index(after: match.lowerBound)
                guard let slash = text[match.upperBound...].firstIndex(of: "/"),
                      let paths = byFolder[String(text[match.lowerBound..<slash])],
                      let path = paths.filter({ text[match.lowerBound...].utf8.starts(with: $0.utf8) })
                        .max(by: { $0.utf8.count < $1.utf8.count }),
                      !MessageFiles.isRegularFile(path) else { continue }

                var lower = match.lowerBound
                var upper = text.index(lower, offsetBy: path.count)
                // Consume only the wrapper the sender uses for inline spaced copies.
                if lower > start, path.contains(where: \.isWhitespace) {
                    let wrapped = AttachmentStore.inlinePath(URL(fileURLWithPath: path))
                    let before = text.index(before: lower)
                    if text[before...].hasPrefix(wrapped) {
                        lower = before
                        upper = text.index(before, offsetBy: wrapped.count)
                    }
                }
                if start < lower { result.append(["type": "text", "text": String(text[start..<lower])]) }
                result.append(["type": "file", "path": path, "exists": false])
                start = upper
                search = upper
            }
            if result.isEmpty || start < text.endIndex {
                result.append(["type": "text", "text": String(text[start...])])
            }
            return result
        }
    }

    static func message(_ message: DockMessage, copies: Copies) -> [String: Any] {
        let parts = MessageFiles.segments(in: message.text, home: NSHomeDirectory())
        let segments = parts.flatMap { part -> [[String: Any]] in
            switch part {
            case .text(let value): return copies.split(value)
            case .file(let file):
                return [["type": "file", "path": file.path, "exists": true]]
            }
        }
        return [
            "id": message.id, "role": message.role.rawValue, "text": message.text,
            "source": message.source.rawValue, "createdAt": timestamp(message.createdAt),
            "laneKey": message.laneKey as Any, "evidence": message.evidence, "segments": segments,
        ]
    }
}
