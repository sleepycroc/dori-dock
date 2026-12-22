import Foundation

public enum InboundFollowError: Error {
    case corruptOffset(URL)
}

public struct InboundFollower: Sendable {
    private let paths: DockPaths
    private let profileId: String

    public init(paths: DockPaths, profileId: String) {
        self.paths = paths
        self.profileId = profileId
    }

    /// Returns the complete lines appended to the inbound file since the last call and records how far it read.
    /// The first call, with no recorded offset, starts at the end of the file and returns nothing.
    public func poll() throws -> [String] {
        let inbound = paths.inboundFile(profileId)
        let recorded = try recordedOffset()
        guard FileManager.default.fileExists(atPath: inbound.path) else {
            if recorded == nil { try record(0) }
            return []
        }
        let handle = try FileHandle(forReadingFrom: inbound)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard let recorded else {
            try record(size)
            return []
        }
        let start = recorded > size ? 0 : recorded
        try handle.seek(toOffset: start)
        let unread = try handle.readToEnd() ?? Data()
        let complete = unread[..<(unread.lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? unread.startIndex)]
        let end = start + UInt64(complete.count)
        if end != recorded { try record(end) }
        return complete.split(separator: UInt8(ascii: "\n")).map { String(decoding: $0, as: UTF8.self) }
    }

    private func recordedOffset() throws -> UInt64? {
        let file = paths.inboundOffsetFile(profileId)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let offset = UInt64(String(decoding: try Data(contentsOf: file), as: UTF8.self)) else {
            throw InboundFollowError.corruptOffset(file)
        }
        return offset
    }

    private func record(_ offset: UInt64) throws {
        let file = paths.inboundOffsetFile(profileId)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(String(offset).utf8).write(to: file, options: .atomic)
    }
}
