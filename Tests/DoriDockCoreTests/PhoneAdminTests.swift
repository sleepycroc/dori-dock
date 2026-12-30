import Darwin
import Foundation
import Testing
import DoriDockCore

struct PhoneAdminTests {
    @Test func socketErrors() {
        let missing = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)/admin.sock")
        #expect(throws: PhoneAdminError.offline) { try PhoneAdminClient(socket: missing).status() }
        let long = missing.appendingPathComponent(String(repeating: "é", count: 52))
        #expect(throws: PhoneAdminError.pathTooLong) { try PhoneAdminClient(socket: long).devices() }
    }

    @Test(arguments: ["status", "pair", "devices", "revoke"])
    func sharedWireContract(_ operation: String) async throws {
        var template = Array("/tmp/dock.XXXXXX".utf8CString)
        try #require(mkdtemp(&template) != nil)
        let directory = URL(fileURLWithPath: String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self))
        defer { try? FileManager.default.removeItem(at: directory) }
        let endpoint = directory.appendingPathComponent("admin.sock")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("phone/proto/fixtures/admin-\(operation).json")
        let reply = try Data(contentsOf: fixture)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: endpoint.path.utf8) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
        }
        try #require(bound == 0)
        try #require(listen(fd, 1) == 0)
        let server = Task.detached {
            let peer = accept(fd, nil, nil)
            try #require(peer >= 0)
            let stream = FileHandle(fileDescriptor: peer, closeOnDealloc: true)
            defer { try? stream.close() }
            var request = Data()
            while request.last != 10 {
                let byte = try #require(try stream.read(upToCount: 1))
                request.append(byte)
            }
            try stream.write(contentsOf: reply)
            return request
        }
        let client = PhoneAdminClient(socket: endpoint)
        switch operation {
        case "status":
            let result = try client.status()
            #expect(result.version == "0.4.0")
            #expect(result.port == 7414)
            #expect(result.deviceCount == 2)
            #expect(result.addresses == ["100.64.0.1"])
            #expect(result.fingerprint.hasPrefix("c0ffee"))
        case "pair":
            let pair = try client.pair(dev: true)
            #expect(pair.link.hasPrefix("dori-dock://pair?"))
            #expect(pair.expiresAt == "2026-12-25T09:05:00Z")
        case "devices":
            #expect(try client.devices().map(\.name) == ["My iPhone", "Pixel"])
        default:
            #expect(try client.revoke(id: "dev_3f") == "revoked dev_3f9c2a7b1e604d58")
        }
        let data = try await server.value
        let request = try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let method = ["devices": "devices.list", "revoke": "devices.revoke"][operation] ?? operation
        let params: NSDictionary = operation == "pair" ? ["dev": true] : operation == "revoke" ? ["id": "dev_3f"] : [:]
        #expect(request == ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as NSDictionary)
    }
}
