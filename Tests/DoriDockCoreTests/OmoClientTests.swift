import DoriDockCore
import Foundation
import Testing

/// An `omo` executable stand-in that records its arguments and answers with fixed output and exit status.
struct FakeOmo {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder: URL
    var executable: URL { folder.appendingPathComponent("omo") }
    var client: OmoClient { OmoClient(executable: executable) }

    init(exitStatus: Int32 = 0, stdout: String = #"{"kind":"ok"}"#, stderr: String = "", subfolder: String = "") throws {
        folder = root.appendingPathComponent(subfolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(stdout.utf8).write(to: folder.appendingPathComponent("stdout"))
        try Data(stderr.utf8).write(to: folder.appendingPathComponent("stderr"))
        let script = """
        #!/bin/sh
        here="$(dirname "$0")"
        printf '%s\\0' "$@" > "$here/argv"
        env > "$here/env"
        cat "$here/stdout"
        cat "$here/stderr" >&2
        exit \(exitStatus)
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    /// The arguments of the last run, or nil when omo never ran.
    func arguments() throws -> [String]? {
        guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent("argv").path) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: false)
            .dropLast().map(String.init)
    }

    /// The `NAME=value` lines omo ran with, or nil when omo never ran.
    func environment() -> [String]? {
        FileManager.default.contents(atPath: folder.appendingPathComponent("env").path)
            .map { String(decoding: $0, as: UTF8.self).split(separator: "\n").map(String.init) }
    }

    func remove() {
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }
}

struct OmoClientTests {
    private static let notFound = #"{"kind":"error","error":{"code":"not_found","message":"No visible thread"}}"#

    @Test(arguments: [(LeadSendMode.steer, "auto"), (.followUp, "follow_up")])
    func sendPassesModeKeyTargetAndTextAsSeparateArguments(mode: LeadSendMode, omoMode: String) throws {
        let omo = try FakeOmo()
        defer { omo.remove() }
        let text = #"INBOUND dock work t 1970-01-01T00:00:00Z owner "--json $(date)""#
        try omo.client.send(text, to: "lead-1", mode: mode, idempotencyKey: "m1")
        #expect(try omo.arguments() == [
            "thread", "send", "--all-scope", "--json", "--mode", omoMode, "--idempotency-key", "m1", "lead-1", text,
        ])
    }

    @Test func profileEnvironmentReachesOmoForSendAndList() throws {
        let omo = try FakeOmo(stdout: #"{"kind":"ok","threads":[]}"#)
        defer { omo.remove() }
        try omo.client.send("x", to: "lead", mode: .steer, idempotencyKey: "k", environment: ["OMO_GPT_ACCOUNT": "dock-test"])
        #expect(omo.environment()?.contains("OMO_GPT_ACCOUNT=dock-test") == true)
        #expect(omo.environment()?.contains { $0.hasPrefix("HOME=") } == true)
        _ = try omo.client.threads(environment: ["DOCK_TEST_ACCOUNT": "list"])
        #expect(omo.environment()?.contains("DOCK_TEST_ACCOUNT=list") == true)
    }

    @Test func failuresCarryOmosMessageOrItsLastErrorLine() throws {
        let rejected = try FakeOmo(exitStatus: 1, stdout: Self.notFound, stderr: "omo thread send: not_found\n")
        defer { rejected.remove() }
        #expect(throws: OmoError.failed(command: "send", reason: "No visible thread")) {
            try rejected.client.send("x", to: "lead", mode: .steer, idempotencyKey: "k")
        }
        let usage = try FakeOmo(exitStatus: 2, stdout: "", stderr: "thread tui: probe\nomo thread send: expects 2 argument(s)\n\n")
        defer { usage.remove() }
        #expect(throws: OmoError.failed(command: "send", reason: "omo thread send: expects 2 argument(s)")) {
            try usage.client.send("x", to: "lead", mode: .steer, idempotencyKey: "k")
        }
        let silent = try FakeOmo(exitStatus: 3, stdout: "")
        defer { silent.remove() }
        #expect(throws: OmoError.failed(command: "list", reason: "exit status 3")) { try silent.client.threads() }
    }

    @Test func threadListDecodesRowsAndRejectsOtherOutput() throws {
        let list = #"{"kind":"ok","threads":[{"thread":"t1","name":"Lead","state":"idle","cwd":"/w","extra":1},{"thread":"t2"}]}"#
        let omo = try FakeOmo(stdout: list)
        defer { omo.remove() }
        let threads = try omo.client.threads()
        #expect(try omo.arguments() == ["thread", "list", "--all-scope", "--json"])
        #expect(threads.map(\.thread) == ["t1", "t2"])
        #expect(threads.map(\.name) == ["Lead", nil])
        #expect(threads.map(\.cwd) == ["/w", nil])
        let garbled = try FakeOmo(stdout: "threads: t1")
        defer { garbled.remove() }
        #expect(throws: OmoError.unreadableThreadList) { try garbled.client.threads() }
    }

    @Test func homeLauncherWinsOverOmoOnPath() throws {
        let onPath = try FakeOmo()
        defer { onPath.remove() }
        let home = try FakeOmo(subfolder: ".local/bin")
        defer { home.remove() }

        try OmoClient(environment: ["PATH": onPath.folder.path], homeDirectory: home.root.path)
            .send("x", to: "lead", mode: .steer, idempotencyKey: "k")
        #expect(try home.arguments()?.last == "x")
        #expect(home.environment() != nil)
        #expect(try onPath.arguments() == nil)
        #expect(onPath.environment() == nil)
    }

    @Test(arguments: [false, true])
    func omoOnPathRunsWithoutAnExecutableHomeLauncher(homeHasPlainFile: Bool) throws {
        let onPath = try FakeOmo()
        defer { onPath.remove() }
        let home = try FakeOmo(subfolder: ".local/bin")
        defer { home.remove() }
        if homeHasPlainFile {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: home.executable.path)
        } else {
            try FileManager.default.removeItem(at: home.executable)
        }

        try OmoClient(environment: ["PATH": "/nonexistent:\(onPath.folder.path)"], homeDirectory: home.root.path)
            .send("x", to: "lead", mode: .steer, idempotencyKey: "k")
        #expect(try onPath.arguments()?.last == "x")
        #expect(try home.arguments() == nil)
    }

    @Test func sendWithoutAnyOmoReportsItMissing() {
        #expect(throws: OmoError.executableNotFound) {
            try OmoClient(environment: ["PATH": "/nonexistent"], homeDirectory: "/nonexistent")
                .send("x", to: "lead", mode: .steer, idempotencyKey: "k")
        }
    }
}
