import Darwin
import Foundation

public enum PhoneAdminError: LocalizedError, Equatable {
    case pathTooLong, offline, invalidReply
    case receiver(Int, String)

    public var errorDescription: String? {
        switch self {
        case .pathTooLong: "Phone admin socket path exceeds the Unix socket limit. Use a shorter dock root."
        case .offline: "Phone receiver is not running. Open dori-dock or run dori-dock phone install."
        case .invalidReply: "Invalid response from the phone receiver."
        case let .receiver(_, message): message
        }
    }
}

public struct PhoneAdminClient: Sendable {
    public struct Status: Decodable, Sendable {
        public let status, version, fingerprint: String
        public let addresses: [String]
        public let port, deviceCount: Int
    }

    public struct Invitation: Decodable, Sendable {
        public let link, expiresAt: String
    }

    public struct Device: Decodable, Sendable {
        public struct Retention: Decodable, Sendable {
            public let kind: String
            public let days: Int?
        }
        public let id, name, platform, createdAt, lastSeenAt: String
        public let retention: Retention
        public let current: Bool
    }

    private let endpoint: URL

    public init(socket: URL) { endpoint = socket }

    public func status() throws -> Status { try call("status") }

    public func pair(dev: Bool = false) throws -> Invitation {
        try call("pair", Params(dev: dev ? true : nil))
    }

    public func devices() throws -> [Device] {
        struct List: Decodable { let devices: [Device] }
        let result: List = try call("devices.list")
        return result.devices
    }

    public func revoke(id: String) throws -> String {
        struct Revocation: Decodable { let status: String }
        let result: Revocation = try call("devices.revoke", Params(id: id))
        return result.status
    }

    private struct Params: Encodable {
        var dev: Bool?
        var id: String?
    }

    private struct Request: Encodable {
        let jsonrpc = "2.0"
        let id = 1
        let method: String
        let params: Params
    }

    private struct Reply<Result: Decodable>: Decodable {
        struct Failure: Decodable { let code: Int; let message: String }
        let jsonrpc: String
        let id: Int?
        let result: Result?
        let error: Failure?
    }

    private func call<Result: Decodable>(_ method: String, _ params: Params = Params()) throws -> Result {
        let request = Request(method: method, params: params)
        var data = try JSONEncoder().encode(request)
        data.append(10)
        let response = try exchange(data)
        guard let reply = try? JSONDecoder().decode(Reply<Result>.self, from: response),
              reply.jsonrpc == request.jsonrpc, reply.id == request.id else { throw PhoneAdminError.invalidReply }
        if let error = reply.error { throw PhoneAdminError.receiver(error.code, error.message) }
        guard let result = reply.result else { throw PhoneAdminError.invalidReply }
        return result
    }

    private func exchange(_ data: Data) throws -> Data {
        var address = sockaddr_un()
        let path = endpoint.path.utf8
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { throw PhoneAdminError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        address.sun_family = sa_family_t(AF_UNIX)
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var enabled: Int32 = 1
        var timeout = timeval(tv_sec: 6, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
        else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        }
        guard connected == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw PhoneAdminError.offline }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try stream.write(contentsOf: data)
        // The daemon closes the connection after exactly one response.
        var reply = Data()
        while let chunk = try stream.read(upToCount: 8192), !chunk.isEmpty {
            reply.append(chunk)
            guard reply.count <= 1_048_576 else { throw PhoneAdminError.invalidReply }
        }
        return reply
    }
}
