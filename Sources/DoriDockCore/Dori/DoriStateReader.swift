import Foundation

public struct LaneRecord: Decodable, Sendable {
    public enum Status: String, Decodable, Sendable, CaseIterable {
        case working, paused, closed
        case doneClaimed = "done-claimed"
        case verifiedDone = "verified-done"
        case notDone = "not-done"
    }

    public struct Claim: Decodable, Sendable {
        public let evidence: String
    }

    public struct HistoryEntry: Decodable, Sendable {
        public let at: String
        public let status: Status
        public let note: String
    }

    public let key: String
    public let title: String
    public let thread: String
    public let session: String?
    public let openedAt: String
    public let closedAt: String?
    public let claim: Claim?
    public let history: [HistoryEntry]?
    private let recordedStatus: Status?

    private enum CodingKeys: String, CodingKey {
        case key, title, thread, session, openedAt, closedAt, claim, history
        case recordedStatus = "status"
    }

    public var status: Status { closedAt == nil ? recordedStatus ?? .working : .closed }
}

public struct LaneReport: Decodable, Sendable {
    public enum Kind: String, Decodable, Sendable, CaseIterable {
        case milestone, blocker, question, halted, done
    }

    public let at: String
    public let kind: Kind
    public let text: String
}

public enum LaneReadResult: Sendable {
    case record(LaneRecord)
    case unreadable(key: String, reason: String)
    case registryUnavailable(reason: String)
}

public enum JournalError: Error, Equatable {
    case invalidKey(String)
    case unreadable(key: String, reason: String)
    case malformed(key: String, line: Int)
}

public struct DoriStateReader: Sendable {
    private let directory: URL

    public init(stateDirectory: URL) {
        directory = stateDirectory.appendingPathComponent("lanes", isDirectory: true)
    }

    public init(stateDirectory: String) {
        self.init(stateDirectory: URL(fileURLWithPath: stateDirectory, isDirectory: true))
    }

    public init(profile: DoriProfile, locations: ProfileLocations = .init()) throws {
        try self.init(stateDirectory: locations.effectiveStateDirectory(for: profile))
    }

    public func lanes() -> [LaneReadResult] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return [.registryUnavailable(reason: error.localizedDescription)]
        }
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map { file in
            let key = file.deletingPathExtension().lastPathComponent
            do {
                let lane = try JSONDecoder().decode(LaneRecord.self, from: Data(contentsOf: file))
                guard lane.key == key else {
                    return .unreadable(key: key, reason: "Lane key does not match filename")
                }
                return .record(lane)
            } catch {
                return .unreadable(key: key, reason: String(describing: error))
            }
        }
    }

    public func reports(laneKey: String) -> Result<[LaneReport], JournalError> {
        guard laneKey.wholeMatch(of: /[a-z0-9][a-z0-9._-]{1,60}/) != nil else {
            return .failure(.invalidKey(laneKey))
        }
        let file = directory.appendingPathComponent(laneKey).appendingPathComponent("reports.jsonl")
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return .success([])
        } catch {
            return .failure(.unreadable(key: laneKey, reason: error.localizedDescription))
        }

        var reports: [LaneReport] = []
        let decoder = JSONDecoder()
        for (index, line) in data.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
            if line.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) { continue }
            do {
                let event = try decoder.decode(Event.self, from: line)
                guard event.key == laneKey else { return .failure(.malformed(key: laneKey, line: index + 1)) }
                if let report = event.report { reports.append(report) }
            } catch {
                return .failure(.malformed(key: laneKey, line: index + 1))
            }
        }
        return .success(reports)
    }

    private struct Event: Decodable {
        let key: String
        let report: LaneReport?

        enum Field: CodingKey { case key, type, at, text, state }
        enum Category: String, Decodable { case activity, report }
        enum Activity: String, Decodable { case running, stalled }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Field.self)
            key = try fields.decode(String.self, forKey: .key)
            let at = try fields.decode(String.self, forKey: .at)
            let text = try fields.decode(String.self, forKey: .text)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (try? Date.ISO8601FormatStyle(includingFractionalSeconds: at.contains(".")).parse(at)) != nil else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid event"))
            }
            switch try fields.decode(Category.self, forKey: .type) {
            case .activity:
                _ = try fields.decode(Activity.self, forKey: .state)
                report = nil
            case .report:
                report = try LaneReport(from: decoder)
            }
        }
    }
}
