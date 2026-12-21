import DoriDockCore
import Foundation

let result = DockCLI().run(Array(CommandLine.arguments.dropFirst()))
if !result.stdout.isEmpty { print(result.stdout) }
if !result.stderr.isEmpty {
    FileHandle.standardError.write(Data((result.stderr + "\n").utf8))
}
exit(result.exitCode)
