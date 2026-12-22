import DoriDockCore
import Foundation
import Testing

struct InboundFollowerTests {
    private static func line(_ text: String) -> InboundLine {
        let message = DockMessage(id: "msg", threadId: "42", role: .owner, text: text, source: .text, createdAt: Date(timeIntervalSince1970: 0))
        return InboundLine(doriId: "work", message: message)
    }

    private static func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    @Test func firstPollStartsAtTheEndOfAnExistingFile() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        try InboundWriter(paths: paths).append(Self.line("old"))
        let follower = InboundFollower(paths: paths, profileId: "work")
        #expect(try follower.poll() == [])
        #expect(try follower.poll() == [])
    }

    @Test func appendedLinesAreReturnedExactlyOnce() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        let follower = InboundFollower(paths: paths, profileId: "work")
        #expect(try follower.poll() == [])
        let writer = InboundWriter(paths: paths)
        let lines = [Self.line("first"), Self.line("second")]
        for line in lines { try writer.append(line) }
        #expect(try follower.poll() == lines.map { try $0.encoded() })
        #expect(try follower.poll() == [])
    }

    @Test func partialLineIsHeldUntilItsNewlineArrives() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        try InboundWriter(paths: paths).append(Self.line("old"))
        let follower = InboundFollower(paths: paths, profileId: "work")
        #expect(try follower.poll() == [])
        try Self.append("done\n\nhal", to: paths.inboundFile("work"))
        #expect(try follower.poll() == ["done"])
        #expect(try follower.poll() == [])
        try Self.append("f é\n", to: paths.inboundFile("work"))
        #expect(try follower.poll() == ["half é"])
    }

    @Test func shorterReplacementIsReadFromTheStart() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        try InboundWriter(paths: paths).append(Self.line("a long line that is replaced"))
        let follower = InboundFollower(paths: paths, profileId: "work")
        #expect(try follower.poll() == [])
        try Data("new\n".utf8).write(to: paths.inboundFile("work"))
        #expect(try follower.poll() == ["new"])
        #expect(try follower.poll() == [])
    }

    @Test func missingInboundFileReturnsNothingAndKeepsTheOffset() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        let follower = InboundFollower(paths: paths, profileId: "work")
        #expect(try follower.poll() == [])
        #expect(try String(contentsOf: paths.inboundOffsetFile("work"), encoding: .utf8) == "0")
        try Data("one\n".utf8).write(to: paths.inboundFile("work"))
        #expect(try follower.poll() == ["one"])
        try FileManager.default.removeItem(at: paths.inboundFile("work"))
        #expect(try follower.poll() == [])
        #expect(try String(contentsOf: paths.inboundOffsetFile("work"), encoding: .utf8) == "4")
    }

    @Test func restartedFollowerReturnsLinesAppendedWhileNoneRan() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        #expect(try InboundFollower(paths: paths, profileId: "work").poll() == [])
        let line = Self.line("while away")
        try InboundWriter(paths: paths).append(line)
        #expect(try InboundFollower(paths: paths, profileId: "work").poll() == [line.encoded()])
    }

    @Test func corruptOffsetThrowsAndIsNotReset() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        try InboundWriter(paths: paths).append(Self.line("kept"))
        try Data("12x".utf8).write(to: paths.inboundOffsetFile("work"))
        #expect(throws: InboundFollowError.self) { try InboundFollower(paths: paths, profileId: "work").poll() }
        #expect(try String(contentsOf: paths.inboundOffsetFile("work"), encoding: .utf8) == "12x")
    }
}
