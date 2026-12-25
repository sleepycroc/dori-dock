import DoriDockCore
import Foundation
import Testing

extension APICommandTests {
    @Test(arguments: ["photo.png", "project plan.pdf", "project plan (1).pdf", "project plan (1)", "README"])
    func managedCopyWinsOverTrailingProseAndPunctuation(filename: String) throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent(filename)
        try Data([1]).write(to: source)
        let sent = try api("send", "--text", "{attach:1} is ready", "--attach", source.path)
        let target = try #require(sent["threadId"] as? String)
        let directory = paths.attachmentsDirectory(id)
        let folders = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let folder = try #require(folders.first { UUID(uuidString: $0) != nil })
        let path = directory.appendingPathComponent(folder).appendingPathComponent(filename).path
        let service = try ThreadService(profile: profile, paths: paths)
        try service.reply(threadId: target, text: path)
        try service.reply(threadId: target, text: "\(path) is ready")
        try service.reply(threadId: target, text: "See \(path).")
        try service.reply(threadId: target, text: "\(path) is ready for v2.0")
        let appended = try service.send(text: "Please review", source: .text, attachments: [.file(source)])
        let body = try #require(try service.history(threadId: appended, limit: 1).first?.text)
        let second = try #require(body.split(separator: "\n").last.map(String.init))
        for exists in [true, false] {
            if !exists {
                try FileManager.default.removeItem(atPath: path)
                try FileManager.default.removeItem(atPath: second)
            }
            let messages = try #require(try api("messages", "--thread", target)["messages"] as? [Object])
            try #require(messages.count == 5)
            let file: Object = ["type": "file", "path": path, "exists": exists]
            let ready = [file, ["type": "text", "text": " is ready"]] as NSArray
            let punctuated = [["type": "text", "text": "See "], file, ["type": "text", "text": "."]] as NSArray
            let version = [file, ["type": "text", "text": " is ready for v2.0"]] as NSArray
            let expected: [NSArray] = [ready, [file] as NSArray, ready, punctuated, version]
            #expect(messages.compactMap { $0["segments"] as? NSArray } == expected)
            let owner = try #require(try api("messages", "--thread", appended)["messages"] as? [Object])
            let copy: Object = ["type": "file", "path": second, "exists": exists]
            #expect(owner.first?["segments"] as? NSArray == [["type": "text", "text": "Please review\n"], copy] as NSArray)
        }
    }

    @Test func missingPathsRequireExactIndexMatchesAndPreferTheLongest() throws {
        defer { cleanUp() }
        let directory = paths.attachmentsDirectory(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Real sends allocate distinct folders, so seed a shared prefix to exercise the tie.
        let folder = directory.appendingPathComponent(UUID().uuidString)
        let short = folder.appendingPathComponent("a").path
        let long = short + " b.pdf"
        let lines = try [short, long].map { try JSONEncoder().encode(["path": $0]) + Data("\n".utf8) }
        try (lines[0] + lines[1]).write(to: directory.appendingPathComponent(".index.jsonl"))
        let plain = "\n\(folder.path)/unknown.pdf\n\(home.path)/missing.pdf"
        let service = try ThreadService(profile: profile, paths: paths)
        try service.reply(threadId: "prefix", text: "=\(long),\(short)\(plain)")
        let messages = try #require(try api("messages", "--thread", "prefix")["messages"] as? [Object])
        let expected: [Object] = [
            ["type": "text", "text": "="], ["type": "file", "path": long, "exists": false],
            ["type": "text", "text": ","], ["type": "file", "path": short, "exists": false],
            ["type": "text", "text": plain],
        ]
        #expect(messages.first?["segments"] as? NSArray == expected as NSArray)
    }
}
