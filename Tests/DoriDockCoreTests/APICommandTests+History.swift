import DoriDockCore
import Foundation
import Testing

extension APICommandTests {
    private func messageIDs(_ page: Object) throws -> [String] {
        try #require(page["messages"] as? [Object]).compactMap { $0["id"] as? String }
    }

    private func append(_ id: String, to thread: String, in store: ThreadStore) throws {
        try store.appendMessage(DockMessage(id: id, threadId: thread, role: .lane, text: id, source: .cli,
                                            createdAt: Date(timeIntervalSinceReferenceDate: 1)))
    }

    // Every message has the same time, so pages also depend on a stable order.
    @Test func cursorWalksTheWholeThreadOnceAndEndsAtItsFirstMessage() throws {
        defer { cleanUp() }
        let store = try ThreadStore(profileId: id, paths: paths)
        try store.createThread(DockThread(id: "t", createdAt: Date(), updatedAt: Date()))
        for n in 1...5 { try append("m\(n)", to: "t", in: store) }

        let latest = try api("messages", "--thread", "t", "--limit", "2")
        #expect(try messageIDs(latest) == ["m4", "m5"])
        #expect(latest["hasMore"] as? Bool == true)
        #expect(latest["nextBefore"] as? String == "m4")
        let middle = try api("messages", "--thread", "t", "--limit", "2", "--before", "m4")
        #expect(try messageIDs(middle) == ["m2", "m3"])
        #expect(middle["nextBefore"] as? String == "m2")
        let oldest = try api("messages", "--thread", "dock:t", "--limit", "2", "--before", "m2")
        #expect(try messageIDs(oldest) == ["m1"])
        #expect(oldest["hasMore"] as? Bool == false)
        #expect(oldest["nextBefore"] is NSNull)
    }

    @Test func pageBoundariesReportNoOlderMessages() throws {
        defer { cleanUp() }
        let store = try ThreadStore(profileId: id, paths: paths)
        for thread in ["empty", "t"] {
            try store.createThread(DockThread(id: thread, createdAt: Date(), updatedAt: Date()))
        }
        for n in 1...3 { try append("m\(n)", to: "t", in: store) }
        let pages: [(args: [String], ids: [String])] = [
            (["--thread", "empty"], []),
            (["--thread", "t"], ["m1", "m2", "m3"]),
            (["--thread", "t", "--limit", "3"], ["m1", "m2", "m3"]),
            (["--thread", "t", "--limit", "2", "--before", "m3"], ["m1", "m2"]),
            (["--thread", "t", "--before", "m1"], []),
        ]
        for (args, ids) in pages {
            let result = DockCLI(paths: paths).run(["api", "messages", "--dori", id] + args)
            let page = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? Object)
            #expect(try messageIDs(page) == ids, "\(args)")
            #expect(page["hasMore"] as? Bool == false, "\(args)")
            #expect(page["nextBefore"] is NSNull, "\(args)")
        }
    }

    @Test func cursorMustNameAMessageOfTheThread() throws {
        defer { cleanUp() }
        let store = try ThreadStore(profileId: id, paths: paths)
        for thread in ["t", "other"] {
            try store.createThread(DockThread(id: thread, createdAt: Date(), updatedAt: Date()))
            try append("in-" + thread, to: thread, in: store)
        }
        for cursor in ["unknown", "in-other"] {
            let result = DockCLI(paths: paths).run(["api", "messages", "--dori", id, "--thread", "t", "--before", cursor])
            #expect(result.exitCode == 1 && result.stdout.isEmpty)
            #expect(result.stderr.contains(#""code":"not_found""#))
        }
    }
}
