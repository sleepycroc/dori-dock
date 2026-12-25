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
        private let prefixes: Set<String>
        private let byFolder: [String: [String]]

        init(paths: DockPaths, profileId: String) throws {
            let directory = paths.attachmentsDirectory(profileId).absoluteURL
            let prefix = directory.path + "/"
            prefixes = [prefix, "file://" + prefix, directory.absoluteString]
            let indexed = try AttachmentStore(paths: paths, profileId: profileId).indexedPaths()
            byFolder = Dictionary(grouping: indexed.filter { $0.hasPrefix(prefix) }) {
                String($0.dropFirst(prefix.count).prefix { $0 != "/" })
            }
        }

        private func endsToken(_ rest: Substring) -> Bool {
            guard let next = rest.first, !next.isWhitespace else { return true }
            return ".,;:!?)]}>\"'".contains(next) && (rest.dropFirst().first?.isWhitespace ?? true)
        }

        private func match(in input: Substring) -> (path: String, end: String.Index)? {
            guard let prefix = prefixes.first(where: { input.hasPrefix($0) }) else { return nil }
            let folder = input.dropFirst(prefix.count).prefix { $0 != "/" }
            guard let paths = byFolder[String(folder)] else { return nil }
            let isURL = prefix.hasPrefix("file://")
            var longest: (path: String, end: String.Index)?
            for path in paths {
                let forms = isURL
                    ? ["file://" + path, URL(fileURLWithPath: path, isDirectory: false).absoluteString]
                    : [path]
                for form in forms where input.hasPrefix(form) && input.utf8.starts(with: form.utf8) {
                    let end = input.index(input.startIndex, offsetBy: form.count)
                    if end > (longest?.end ?? input.startIndex) { longest = (path, end) }
                }
            }
            return longest
        }

        func split(_ text: String) -> [[String: Any]] {
            var result: [[String: Any]] = []
            var start = text.startIndex
            var search = start
            while search < text.endIndex {
                var lower = search
                search = text.index(after: search)
                guard text[lower] == "/" || text[lower] == "f" else { continue }
                if let previous = text[..<lower].last,
                   !previous.isWhitespace && !"\"'`[({<=".contains(previous) { continue }
                guard let (path, end) = match(in: text[lower...]),
                      !MessageFiles.isRegularFile(path) else { continue }

                var upper = end
                // Consume only the wrapper the sender uses for inline spaced copies.
                if lower > start, text[lower] == "/", path.contains(where: \.isWhitespace) {
                    let wrapped = AttachmentStore.inlinePath(URL(fileURLWithPath: path))
                    let before = text.index(before: lower)
                    if text[before...].hasPrefix(wrapped) {
                        lower = before
                        upper = text.index(before, offsetBy: wrapped.count)
                    }
                }
                guard endsToken(text[upper...]) else { continue }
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
