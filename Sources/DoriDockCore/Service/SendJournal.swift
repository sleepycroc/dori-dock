import Darwin
import Foundation

/// The lock inode stays put across atomic receipt replacements and waiting processes.
final class SendJournal {
    struct Append: Codable {
        let offset: UInt64
        let bytes: Data
    }

    struct Pending: Codable {
        let message: DockMessage
        let inbound: Append?
    }

    private let fd: Int32
    private let receipt: URL
    let id: String

    static func canonicalID(_ value: String) throws -> String {
        guard let uuid = UUID(uuidString: value) else { throw UsageError(message: "Invalid --message-id UUID") }
        return uuid.uuidString.lowercased()
    }

    init(directory: URL, id value: String) throws {
        id = try Self.canonicalID(value)
        let folder = directory.appendingPathComponent("sends", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = folder.appendingPathComponent(id)
        receipt = base.appendingPathExtension("json")
        let descriptor = open(base.appendingPathExtension("lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(descriptor, LOCK_EX) == 0 else {
            let code = errno
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        fd = descriptor
    }

    deinit { close(fd) }

    func save(_ message: DockMessage, inbound: Append?) throws {
        let data = try JSONEncoder().encode(Pending(message: message, inbound: inbound))
        try data.write(to: receipt, options: .atomic)
    }

    func load() throws -> Pending? {
        do { return try JSONDecoder().decode(Pending.self, from: Data(contentsOf: receipt)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func record(_ message: DockMessage, in store: ThreadStore) throws -> String {
        // Delivery is complete. Further retries only repair history, even if the log rotates.
        try save(message, inbound: nil)
        let thread = try store.ensureThread(DockThread(
            id: message.threadId, createdAt: message.createdAt, updatedAt: message.createdAt
        ))
        if thread.status != .working, thread.updatedAt <= message.createdAt {
            try store.updateStatus(id: thread.id, status: .working, at: message.createdAt)
        }
        try store.appendMessage(message)
        try clear()
        return thread.id
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: receipt) }
        catch CocoaError.fileNoSuchFile { return }
    }
}
