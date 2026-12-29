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
        case SettingsValidationError.unknownProfile, ThreadStoreError.missingThread,
             ThreadStoreError.missingMessage:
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
            "placement": thread.placement.rawValue, "source": thread.source.rawValue,
            "customStatus": thread.customStatus as Any, "labels": thread.labels,
        ]
    }

    struct Copies {
        private let store: AttachmentStore
        private let profile: DoriProfile
        /// Original names by the exact bytes of the copy's path.
        private let indexed: [Data: String]
        private let maxSpaces: Int
        private static let closers = ")]>\"'`.,;:!?"
        private let maxClosingSuffix: Int

        init(paths: DockPaths, profile: DoriProfile) throws {
            self.profile = profile
            store = try AttachmentStore(paths: paths, profileId: profile.id)
            let prefix = store.directory.path + "/"
            let entries = try store.index().filter { $0.path.hasPrefix(prefix) }
            let copies = entries.map(\.path)
            indexed = Dictionary(entries.map { (Data($0.path.utf8), $0.originalName) }) { _, last in last }
            maxSpaces = copies.lazy.map { $0.filter(\.isWhitespace).count }.max() ?? 0
            maxClosingSuffix = copies.lazy.map { $0.reversed().prefix(while: Self.closers.contains).count }.max() ?? 0
        }

        var directory: String { store.directory.path }
        var workingDirectory: String { ProfileLocations().workingDirectory(for: profile).standardizedFileURL.path }

        /// `managed` needs dori-dock's own record of this copy: its index, or the message it was sent with.
        private func file(_ path: String, exists: Bool, sentWith recorded: Set<Data>) -> [String: Any] {
            let key = Data(path.utf8)
            let recordedName = indexed[key] ?? (recorded.contains(key) ? (path as NSString).lastPathComponent : nil)
            let name = recordedName.flatMap { store.holdsCopy(at: path) ? $0 : nil }
            var fields: [String: Any] = ["path": path, "exists": exists, "managed": name != nil]
            if let name { fields["name"] = name }
            return fields
        }

        /// The evidence entries that name a file, with their position in `evidence`. A relative path looks like any
        /// other text, so it counts only when the file exists.
        func evidenceFiles(_ evidence: [String]) -> [[String: Any]] {
            evidence.enumerated().compactMap { index, value in
                let url = URL(string: value).flatMap { $0.isFileURL && ["", "localhost"].contains($0.host ?? "") ? $0 : nil }
                let path = url?.path ?? PathExpansion.expand(value, home: NSHomeDirectory())
                guard path.hasPrefix("/") else {
                    let path = ProfileLocations().evidenceFile(value, for: profile).standardizedFileURL.path
                    guard MessageFiles.isRegularFile(path) else { return nil }
                    return file(path, exists: true, sentWith: []).merging(["index": index]) { current, _ in current }
                }
                return file(path, exists: MessageFiles.isRegularFile(path), sentWith: []).merging(["index": index]) { current, _ in current }
            }
        }

        private func matches(in text: String) -> [(range: Range<String.Index>, path: String)] {
            guard !indexed.isEmpty else { return [] }
            let words = text.split(whereSeparator: \.isWhitespace)
            var result: [(Range<String.Index>, String)] = []
            var next = 0
            for i in words.indices where i >= next {
                let first = words[i].drop { "([<\"'`".contains($0) }
                let url = first.hasPrefix("file://")
                guard url || first.first == "/" else { continue }
                // Every additional word needs at least one whitespace character in the indexed path.
                spans: for j in (i...min(i + maxSpaces, words.count - 1)).reversed() {
                    var core = text[first.startIndex..<words[j].endIndex]
                    while let last = core.last, Self.closers.contains(last) { core.removeLast() }
                    // Strip greedily, but a closer can belong to the indexed name itself (e.g. "plan (1)").
                    let suffix = text[core.endIndex..<words[j].endIndex].prefix(maxClosingSuffix)
                    for end in Array(suffix.indices) + [suffix.endIndex] {
                        let token = text[first.startIndex..<end]
                        let path = url ? String(token.dropFirst("file://".count)).removingPercentEncoding : String(token)
                        guard let path, indexed[Data(path.utf8)] != nil else { continue }
                        result.append((first.startIndex..<end, path))
                        next = j + 1
                        break spans
                    }
                }
            }
            return result
        }

        func segments(of message: DockMessage) -> [[String: Any]] {
            let text = message.text
            // Slack text cannot designate files on the owner's Mac.
            if message.source == .slack { return [["type": "text", "text": text]] }
            let recorded = Set(store.recordedCopies(of: message).map { Data($0.utf8) })
            var result: [[String: Any]] = []
            func segment(_ path: String, exists: Bool) -> [String: Any] {
                file(path, exists: exists, sentWith: recorded).merging(["type": "file"]) { current, _ in current }
            }
            func appendUnmanaged(_ remainder: Substring) {
                guard !remainder.isEmpty else { return }
                let parts = MessageFiles.segments(in: String(remainder), home: NSHomeDirectory()) { path in
                    indexed[Data(path.utf8)] == nil && MessageFiles.isRegularFile(path)
                }
                for part in parts {
                    switch part {
                    case .text(let value): result.append(["type": "text", "text": value])
                    case .file(let file): result.append(segment(file.path, exists: true))
                    }
                }
            }
            var start = text.startIndex
            for (range, path) in matches(in: text) {
                appendUnmanaged(text[start..<range.lowerBound])
                result.append(segment(path, exists: FileManager.default.fileExists(atPath: path)))
                start = range.upperBound
            }
            appendUnmanaged(text[start...])
            return result
        }
    }

    static func message(_ message: DockMessage, copies: Copies) -> [String: Any] {
        return [
            "id": message.id, "role": message.role.rawValue, "text": message.text,
            "requesterThread": message.requesterThread as Any,
            "source": message.source.rawValue, "createdAt": timestamp(message.createdAt),
            "laneKey": message.laneKey as Any, "evidence": message.evidence,
            "evidenceFiles": copies.evidenceFiles(message.evidence), "segments": copies.segments(of: message),
        ]
    }
}
