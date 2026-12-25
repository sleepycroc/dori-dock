import DoriDockCore
import Foundation
import Testing

extension APICommandTests {
    /// Whether each reported file is managed, and under which name.
    private func provenance(_ files: Any?) throws -> [String: String?] {
        try Dictionary(#require(files as? [Object]).filter { $0["path"] != nil }.map { file in
            let path = try #require(file["path"] as? String)
            let managed = try #require(file["managed"] as? Bool)
            #expect(managed == (file["name"] != nil), "\(path)")
            return (path, file["name"] as? String)
        }) { _, last in last }
    }

    @Test func copiesKeepProvenanceAndOriginalNameWithAndWithoutTheIndex() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("a \"b\".txt")
        try Data([1]).write(to: source)
        let sent = try api("send", "--attach", source.path)
        let thread = try #require(sent["threadId"] as? String)
        func files() throws -> [String: String?] {
            let messages = try #require(try api("messages", "--thread", thread)["messages"] as? [Object])
            return try provenance(messages.first?["segments"])
        }
        let copy = try #require(try files().keys.first)
        #expect(try files() == [copy: "a \"b\".txt"])

        // A copy from before the index existed: it is known by its place, and its original name is not recorded.
        let index = paths.attachmentsDirectory(id).appendingPathComponent(".index.jsonl")
        let entries = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        #expect(try files() == [copy: "a _b_.txt"])

        try entries.write(to: index)
        try FileManager.default.moveItem(atPath: copy, toPath: home.appendingPathComponent("moved").path)
        #expect(try files() == [copy: "a \"b\".txt"])
    }

    @Test func pathsThatAreNotCopiesAreNeverManaged() throws {
        defer { cleanUp() }
        let directory = paths.attachmentsDirectory(id)
        let folder = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let outside = home.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        let secret = outside.appendingPathComponent("secret.txt")
        let loose = directory.appendingPathComponent("loose.txt")
        for file in [secret, loose] { try Data([1]).write(to: file) }
        let link = folder.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
        let linkedFolder = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: outside)
        let paths = [
            secret.path, loose.path, link.path, linkedFolder.path + "/secret.txt",
            directory.path + "/../../outside/secret.txt", folder.path + "/../loose.txt",
        ]
        let service = try ThreadService(profile: profile, paths: self.paths)
        try service.reply(threadId: "t", text: paths.joined(separator: "\n"))
        // An index entry must not turn any of them into a copy.
        for indexed in [false, true] {
            if indexed {
                let lines = try paths.map { try JSONEncoder().encode(["path": $0]) + Data("\n".utf8) }
                try Data(lines.joined()).write(to: directory.appendingPathComponent(".index.jsonl"))
            }
            let messages = try #require(try api("messages", "--thread", "t")["messages"] as? [Object])
            let files = try provenance(messages.first?["segments"])
            // Without an entry, a link to a file is plain text and not reported at all.
            let reported = paths.filter { indexed || $0 != link.path }
            #expect(files == Dictionary(uniqueKeysWithValues: reported.map { ($0, String?.none) }), "indexed=\(indexed)")
        }
    }

    @Test func evidenceFilesReportPositionExistenceAndProvenance() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("proof file.txt")
        try Data([1]).write(to: source)
        let copy = try AttachmentStore(paths: paths, profileId: id).importFile(at: source)
        let store = try ThreadStore(profileId: id, paths: paths)
        try store.createThread(DockThread(id: "t", createdAt: Date(), updatedAt: Date()))
        let evidence = ["https://example.com/a", copy.path, "swift test ok", source.absoluteString, "/missing/file"]
        try store.appendMessage(DockMessage(id: "m", threadId: "t", role: .lane, text: "done", source: .cli,
                                            createdAt: Date(), evidence: evidence))

        let history = try api("messages", "--thread", "t")
        #expect(history["attachmentsDirectory"] as? String == paths.attachmentsDirectory(id).path)
        let message = try #require((history["messages"] as? [Object])?.first)
        #expect(message["evidence"] as? [String] == evidence)
        let expected: [Object] = [
            ["index": 1, "path": copy.path, "exists": true, "managed": true, "name": "proof file.txt"],
            ["index": 3, "path": source.path, "exists": true, "managed": false],
            ["index": 4, "path": "/missing/file", "exists": false, "managed": false],
        ]
        #expect(message["evidenceFiles"] as? NSArray == expected as NSArray)
    }
}
