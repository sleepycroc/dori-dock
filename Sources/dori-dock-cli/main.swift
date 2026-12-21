import DoriDockCore
import Foundation

let usage = """
dori-dock \(DoriDock.version)
The command Dori calls to reach the dori-dock app.

usage: dori-dock <command> [options]

  --help       print this help
  --version    print the version
"""

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case nil, "--help", "-h", "help":
    print(usage)
case "--version":
    print(DoriDock.version)
default:
    FileHandle.standardError.write(Data("dori-dock: unknown command \(arguments[0])\n\(usage)\n".utf8))
    exit(64)
}
