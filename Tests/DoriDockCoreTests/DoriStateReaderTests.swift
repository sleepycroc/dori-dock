import DoriDockCore
import Foundation
import Testing

func adapterHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

struct DoriStateReaderTests {
    @Test func missingLanesDirectoryReturnsAnEmptyRegistry() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = DoriStateReader(stateDirectory: home)
        #expect(reader.lanes().isEmpty)
    }

    @Test func fileInsteadOfLanesDirectoryReportsUnavailableRegistry() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("not a directory".utf8).write(to: home.appendingPathComponent("lanes"))

        let results = DoriStateReader(stateDirectory: home).lanes()
        try #require(results.count == 1)
        guard case .registryUnavailable(let reason) = results[0] else {
            Issue.record("Expected a registry error rather than a lane record or per-lane error")
            return
        }
        #expect(!reason.isEmpty)
    }

    @Test func profileRegistryKeepsValidLanesBesideUnreadableFiles() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent("custom/lanes")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: home.path, stateDirOverride: "~/custom")
        let reader = try DoriStateReader(profile: profile, locations: ProfileLocations(homeDirectory: home.path))
        try Data("{".utf8).write(to: directory.appendingPathComponent("bad.json"))
        let record = """
        {"key":"job","title":"Build","thread":"dock:42","status":"paused","session":"s1",
         "openedAt":"2026-01-01T00:00:00Z","claim":{"evidence":"log.txt"},
         "history":[{"at":"2026-01-01T01:00:00Z","status":"paused","note":"hold"}]}
        """
        try Data(record.utf8).write(to: directory.appendingPathComponent("job.json"))
        let legacy = #"{"key":"old","title":"Old","thread":"none","openedAt":"2025-01-01T00:00:00Z","closedAt":"2025-01-02T00:00:00Z"}"#
        try Data(legacy.utf8).write(to: directory.appendingPathComponent("old.json"))
        let results = reader.lanes()
        try #require(results.count == 3)
        guard case .unreadable("bad", _) = results[0], case .record(let lane) = results[1],
              case .record(let old) = results[2] else {
            Issue.record("Expected one bad file and two records")
            return
        }
        #expect(lane.thread == "dock:42")
        #expect(lane.status == .paused)
        #expect(lane.session == "s1")
        #expect(lane.claim?.evidence == "log.txt")
        #expect(lane.history?.first?.note == "hold")
        #expect(old.status == .closed)
    }

    @Test func journalErrorsStayLocalAndActivityDoesNotReplaceTheLastReport() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = DoriStateReader(stateDirectory: home)
        let journal = """
        {"type":"report","key":"job","at":"2026-01-01T00:00:00Z","kind":"milestone","text":"built"}
        {"type":"report","key":"job","at":"2026-01-01T00:00:01.123Z","kind":"question","text":"ship?"}
        {"type":"activity","key":"job","at":"2026-01-01T00:00:02Z","state":"running","text":"active"}
        """
        for key in ["job", "bad"] {
            let directory = home.appendingPathComponent("lanes/\(key)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let content = key == "job" ? journal : journal.replacingOccurrences(of: "job", with: "bad") + "\n{"
            try Data(content.utf8).write(to: directory.appendingPathComponent("reports.jsonl"))
        }
        #expect(throws: JournalError.malformed(key: "bad", line: 4)) { try reader.reports(laneKey: "bad").get() }
        let reports = try reader.reports(laneKey: "job").get()
        #expect(reports.map(\.kind) == [.milestone, .question])
        #expect(reports.last?.text == "ship?")
        #expect(try reader.reports(laneKey: "absent").get().isEmpty)
        #expect(throws: JournalError.invalidKey("..")) { try reader.reports(laneKey: "..").get() }
    }

    @Test(arguments: LaneRecord.Status.allCases)
    func latestReportDeterminesNonterminalStatus(status: LaneRecord.Status) {
        let terminal = status == .closed || status == .verifiedDone
        let cases: [(LaneReport.Kind?, ThreadStatus)] = [
            (nil, .working), (.milestone, .working), (.question, .waiting),
            (.blocker, .waiting), (.halted, .waiting), (.done, .done),
        ]
        for (kind, expected) in cases {
            let result = ThreadStatusMapper.status(laneStatus: status, lastReportKind: kind)
            #expect(result == (terminal ? .done : expected))
        }
    }

    @Test func unlinkedThreadWaitsOnlyAfterDoriReplies() {
        #expect(ThreadStatusMapper.status(laneStatus: nil, lastReportKind: nil, lastMessageRole: .owner) == .working)
        #expect(ThreadStatusMapper.status(laneStatus: nil, lastReportKind: nil, lastMessageRole: .dori) == .waiting)
    }
}
