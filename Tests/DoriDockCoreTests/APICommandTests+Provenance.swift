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

        // A copy from before the index existed: its message records it, but not its original name.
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

    private var index: URL { paths.attachmentsDirectory(id).appendingPathComponent(".index.jsonl") }

    private func files(in thread: String, message: Int = 0) throws -> [String: String?] {
        let messages = try #require(try api("messages", "--thread", thread)["messages"] as? [Object])
        return try provenance(messages[message]["segments"])
    }

    /// The provenance of a path that a text-only send, a reply and a lane's evidence name.
    private func mentions(of path: String) throws -> [[String: String?]] {
        let sent = try #require(try api("send", "--text", path)["threadId"] as? String)
        try ThreadService(profile: profile, paths: paths).reply(threadId: sent, text: path)
        let evidence = [path, URL(fileURLWithPath: path).absoluteString]
        try ThreadStore(profileId: id, paths: paths).appendMessage(DockMessage(
            id: UUID().uuidString, threadId: sent, role: .lane, text: "done", source: .cli, createdAt: Date(), evidence: evidence
        ))
        let messages = try #require(try api("messages", "--thread", sent)["messages"] as? [Object])
        return try [provenance(messages[0]["segments"]), provenance(messages[1]["segments"]),
                    provenance(messages[2]["evidenceFiles"])]
    }

    // The app of that time left either markers or nothing where the files went.
    @Test func copiesFromBeforeTheIndexAreManagedInTheMessageTheyWereSentWith() throws {
        defer { cleanUp() }
        let photo = home.appendingPathComponent("photo.png")
        let plan = home.appendingPathComponent("project plan (1).pdf")
        for file in [photo, plan] { try Data([1]).write(to: file) }
        let service = try ThreadService(profile: profile, paths: paths)
        let marker = MessageDraft.marker
        for typed in ["", " Look at these \n", marker + marker, "See \(marker), then\n\(marker) please", "\(marker)!\(marker)\n"] {
            let thread = try service.send(text: typed, source: .text, attachments: [.file(photo), .file(plan)])
            try FileManager.default.removeItem(at: index)
            #expect(Set(try files(in: thread).values) == ["photo.png", "project plan (1).pdf"], "\(typed)")
        }
    }

    // Attached before the dictation, after it, or listed below it as the first version did.
    @Test func dictatedCopiesFromBeforeTheIndexAreManaged() throws {
        defer { cleanUp() }
        let photo = home.appendingPathComponent("photo.png")
        let plan = home.appendingPathComponent("project plan (1).pdf")
        for file in [photo, plan] { try Data([1]).write(to: file) }
        let service = try ThreadService(profile: profile, paths: paths)
        let marker = MessageDraft.marker
        let drafts = [
            ("\(marker)\(marker) please read", "\(marker)\(marker) please read"),
            ("please read", "please read\(marker)\(marker)"),
            ("please read", "please \(marker), read \(marker)now"),
            ("please read", "please read"),
        ]
        for (transcript, text) in drafts {
            let thread = try service.send(text: text, source: .voice, rawInput: transcript,
                                          attachments: [.file(photo), .file(plan)])
            try FileManager.default.removeItem(at: index)
            #expect(Set(try files(in: thread).values) == ["photo.png", "project plan (1).pdf"], "\(text)")
        }
    }

    @Test func dictatedMessageProvesOnlyCopiesMadeForIt() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("photo.png")
        try Data([1]).write(to: source)
        let service = try ThreadService(profile: profile, paths: paths)
        let marker = MessageDraft.marker
        let sent = try service.send(text: "Look \(marker) is ready", source: .voice, rawInput: "Look is ready",
                                    attachments: [.file(source)])
        try FileManager.default.removeItem(at: index)
        let copy = try #require(try files(in: sent).keys.first)
        #expect(try files(in: sent) == [copy: "photo.png"])

        // The owner replaced the token of a dictated draft with a path. The stored fields equal those of a real copy.
        let folder = (copy as NSString).deletingLastPathComponent
        let sibling = folder + "/unrelated.txt"
        try Data([2]).write(to: URL(fileURLWithPath: sibling))
        for path in [sibling, copy] {
            let edited = try service.send(text: "\(path) please read", source: .voice, rawInput: "\(marker) please read")
            #expect(try files(in: edited) == [path: nil])
        }
        // A file whose name continues with the words after the copy is not what was sent.
        let longer = copy + " is ready"
        try Data([3]).write(to: URL(fileURLWithPath: longer))
        #expect(try files(in: sent) == [longer: nil])

        // Folders restored from a backup are newer than the message, and prove nothing.
        for offset in [-3600.0, 3600] {
            let other = try ThreadService(profile: profile, paths: paths, now: { Date().addingTimeInterval(offset) })
            let thread = try other.send(text: "Look \(marker)", source: .voice, rawInput: "Look", attachments: [.file(source)])
            try FileManager.default.removeItem(at: index)
            #expect(try Array(files(in: thread).values) == [nil], "\(offset)")
        }
    }

    @Test func fileBesideACopyIsNotManaged() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("a \"b\".txt")
        try Data([1]).write(to: source)
        let thread = try #require(try api("send", "--attach", source.path)["threadId"] as? String)
        let copy = try #require(try files(in: thread).keys.first)
        let folder = URL(fileURLWithPath: copy).deletingLastPathComponent()
        let sibling = folder.appendingPathComponent("unrelated.txt").path
        try Data([2]).write(to: URL(fileURLWithPath: sibling))
        for indexed in [true, false] {
            if !indexed { try FileManager.default.removeItem(at: index) }
            #expect(try mentions(of: sibling) == Array(repeating: [sibling: nil], count: 3), "indexed=\(indexed)")
            #expect(try files(in: thread) == [copy: indexed ? "a \"b\".txt" : "a _b_.txt"])
        }
        // An edited dictation differs from its transcript just as an attachment would make it.
        let service = try ThreadService(profile: profile, paths: paths)
        let dictated = try service.send(text: "Look\n" + sibling, source: .voice, rawInput: "Look")
        #expect(try files(in: dictated) == [sibling: nil])

        let renamed = folder.appendingPathComponent("renamed.txt").path
        try FileManager.default.moveItem(atPath: copy, toPath: renamed)
        #expect(try mentions(of: renamed) == Array(repeating: [renamed: nil], count: 3))
    }

    @Test func linkedAttachmentsDirectoryAddsNoCopies() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("notes.txt")
        try Data([1]).write(to: source)
        let thread = try #require(try api("send", "--attach", source.path)["threadId"] as? String)
        let copy = try #require(try files(in: thread).keys.first)
        let directory = paths.attachmentsDirectory(id)
        let elsewhere = home.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: directory, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: elsewhere)
        let folder = UUID().uuidString
        try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent(folder), withIntermediateDirectories: false)
        try Data([2]).write(to: elsewhere.appendingPathComponent(folder + "/example.txt"))
        let outside = directory.path + "/\(folder)/example.txt"
        #expect(try mentions(of: outside) == Array(repeating: [outside: nil], count: 3))
        // The recorded copy moved along with the directory.
        #expect(try files(in: thread) == [copy: "notes.txt"])
    }

    @Test func linkInPlaceOfACopyIsNotManagedEvenInsideTheDirectory() throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent("notes.txt")
        try Data([1]).write(to: source)
        let thread = try #require(try api("send", "--attach", source.path)["threadId"] as? String)
        let other = try #require(try api("send", "--attach", source.path)["threadId"] as? String)
        let copy = try #require(try files(in: thread).keys.first)
        let target = try #require(try files(in: other).keys.first)
        try FileManager.default.removeItem(atPath: copy)
        try FileManager.default.createSymbolicLink(atPath: copy, withDestinationPath: target)
        #expect(try files(in: thread) == [copy: nil])

        let folder = (copy as NSString).deletingLastPathComponent
        try FileManager.default.removeItem(atPath: folder)
        try FileManager.default.createSymbolicLink(atPath: folder, withDestinationPath: (target as NSString).deletingLastPathComponent)
        #expect(try files(in: thread) == [copy: nil])
        #expect(try files(in: other) == [target: "notes.txt"])
    }

    @Test func relativeEvidenceResolvesAgainstTheWorkingDirectory() throws {
        defer { cleanUp() }
        let project = home.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("out"), withIntermediateDirectories: true)
        for name in ["report.txt", "out/my notes.txt", "../outside.txt"] {
            try Data([1]).write(to: project.appendingPathComponent(name))
        }
        var profile = profile
        profile.workingDirectory = project.path
        try SettingsStore(paths: paths, locations: .init()).save(DockSettings(profiles: [profile]))
        let store = try ThreadStore(profileId: id, paths: paths)
        try store.createThread(DockThread(id: "t", createdAt: Date(), updatedAt: Date()))
        let evidence = ["report.txt", "swift test ok", "./out/my notes.txt", "gone.txt", "out", "https://example.com/a", "../outside.txt"]
        try store.appendMessage(DockMessage(id: "m", threadId: "t", role: .lane, text: "done", source: .cli,
                                            createdAt: Date(), evidence: evidence))

        let history = try api("messages", "--thread", "t")
        #expect(history["workingDirectory"] as? String == project.path)
        let message = try #require((history["messages"] as? [Object])?.first)
        let expected: [Object] = [(0, project.path + "/report.txt"), (2, project.path + "/out/my notes.txt"), (6, home.path + "/outside.txt")]
            .map { ["index": $0.0, "path": $0.1, "exists": true, "managed": false] }
        #expect(message["evidenceFiles"] as? NSArray == expected as NSArray)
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
