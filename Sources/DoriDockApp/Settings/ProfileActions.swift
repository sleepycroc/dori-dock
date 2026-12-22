import AppKit
import DoriDockCore
import SwiftUI

struct ProfileActions: View {
    let profile: DoriProfile
    private let paths = DockPaths()
    @State private var status = ""
    @State private var copyStatus = ""

    private var cliPath: String? {
        guard let cli = Bundle.main.resourceURL?.appendingPathComponent("bin/dori-dock"),
              FileManager.default.isExecutableFile(atPath: cli.path) else { return nil }
        return cli.path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                switch profile.delivery {
                case .inboundFile:
                    Text("Inbound: \(paths.inboundFile(profile.id).path)")
                case .omoThread(let thread, let mode, _):
                    Text("Delivers with omo thread send to \(thread) (\(mode.title))")
                }
            }
            .foregroundStyle(.secondary)
            HStack {
                Button("Install hooks") { install() }
                Button("Copy lead instructions") { copyInstructions() }
            }
            if !status.isEmpty { Text(status) }
            if !copyStatus.isEmpty { Text(copyStatus) }
        }
        .font(.callout)
        .textSelection(.enabled)
    }

    private func install() {
        guard let cliPath else {
            status = "Cannot install hooks: the bundled dori-dock CLI is missing or not executable."
            return
        }
        do {
            let backup = try HookInstaller(profile: profile, cliPath: cliPath).install()
            if let backup {
                status = "Hooks installed. Backup: \(backup.path)"
            } else {
                status = "Hooks are installed. No backup was needed."
            }
        } catch HookInstallError.invalidConfig {
            status = "The config must be a JSON object."
        } catch HookInstallError.invalidHooks {
            status = "The hooks entry in the config must be a JSON object."
        } catch {
            status = "Cannot install hooks: \(error.localizedDescription)"
        }
    }

    private func copyInstructions() {
        guard let cliPath else {
            copyStatus = "Cannot copy instructions: the bundled dori-dock CLI is missing or not executable."
            return
        }
        let text = LeadInstructions.generate(profile: profile, paths: paths, cliPath: cliPath)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        copyStatus = pasteboard.setString(text, forType: .string)
            ? "Lead instructions copied." : "Could not write to the clipboard."
    }
}
