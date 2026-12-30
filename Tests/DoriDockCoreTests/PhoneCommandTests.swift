import Foundation
import Testing
@testable import DoriDockCore

struct PhoneCommandTests {
    @Test func terminalQRHasUprightFinderPatterns() throws {
        let rows = try PhoneCommand.qr("dori-dock://pair?v=1").split(separator: "\n").flatMap { line in
            let cells = line.dropFirst("\u{1B}[30;107m".count).dropLast("\u{1B}[0m".count)
            return [cells.map { "▀█".contains($0) }, cells.map { "▄█".contains($0) }]
        }
        let top = try #require(rows.firstIndex { $0.contains(true) })
        let bottom = try #require(rows.lastIndex { $0.contains(true) })
        let left = try #require(rows[top].firstIndex(of: true))
        let finder = [true, false, true, true, true, false, true]
        #expect(Array(rows[top + 3].dropFirst(left).prefix(7)) == finder)
        #expect(Array(rows[top + 3].dropLast(left).suffix(7)) == finder)
        #expect(Array(rows[bottom - 3].dropFirst(left).prefix(7)) == finder)
    }

    @Test func commands() throws {
        #expect(try PhoneCommand(["status"]) == .status)
        #expect(try PhoneCommand(["pair"]) == .pair(dev: false))
        #expect(try PhoneCommand(["pair", "--dev"]) == .pair(dev: true))
        #expect(try PhoneCommand(["devices"]) == .devices)
        #expect(try PhoneCommand(["revoke", "dev_3f"]) == .revoke("dev_3f"))
        #expect(try PhoneCommand(["install"]) == .install)
        #expect(try PhoneCommand(["uninstall"]) == .uninstall(purge: false))
        #expect(try PhoneCommand(["uninstall", "--purge"]) == .uninstall(purge: true))
    }

    @Test func usageAndRuntimeErrors() {
        let cli = DockCLI(paths: DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        for args in [[], ["revoke"], ["revoke", "--dev"], ["revoke", ""], ["pair", "--purge"],
                     ["status", "--dev"], ["uninstall", "--purge", "--purge"]] {
            #expect(cli.run(["phone"] + args).exitCode == 64)
        }
        #expect(cli.run(["phone", "install"]).exitCode == 1)
        #expect(cli.run(["phone", "status"]).exitCode == 1)
    }
}
