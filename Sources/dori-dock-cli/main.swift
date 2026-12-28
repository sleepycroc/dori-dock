import DoriDockCore
import Foundation

let result = await DockCLI().execute(Array(CommandLine.arguments.dropFirst()), emit: {
    FileHandle.standardOutput.write(Data(($0 + "\n").utf8))
})
if !result.stdout.isEmpty { print(result.stdout) }
if !result.stderr.isEmpty {
    FileHandle.standardError.write(Data((result.stderr + "\n").utf8))
}
exit(result.exitCode)
