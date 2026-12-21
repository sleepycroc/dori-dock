import Foundation

struct UsageError: Error {
    let message: String
}

enum Command {
    case reply(thread: String, text: String, key: String?)
    case done(thread: String, text: String?, key: String?)
    case rename(thread: String, title: String)
    case send(thread: String?, text: String)
    case hooks(write: Bool)
    case instructions

    static let help = """
    dori-dock \(DoriDock.version)
    Usage: dori-dock <command> [options]

      reply --dori ID --thread REF --text T [--key K]
      done --dori ID --thread REF [--text T] [--key K]
      rename --dori ID --thread REF --title T
      send --dori ID [--thread REF] --text T
      hooks --dori ID [--write]
      instructions --dori ID
      --help
      --version

    REF is dock:<id> or <id>. Send prints the thread ID.
    Hooks prints JSON unless --write is given, then prints the backup path if created.
    """

    static func parse(_ arguments: [String]) throws -> (profileId: String, command: Command) {
        guard let name = arguments.first else { throw UsageError(message: "Missing command") }
        var options: [String: String] = [:]
        var tokens = arguments.dropFirst().makeIterator()
        while let flag = tokens.next() {
            guard options[flag] == nil else { throw UsageError(message: "Duplicate option \(flag)") }
            switch flag {
            case "--write":
                options[flag] = ""
            case "--dori", "--thread", "--text", "--key", "--title":
                // Hook text is one literal argv element, even when it looks like a flag.
                guard let value = tokens.next(),
                      flag == "--text" || flag == "--title" || !value.hasPrefix("--") else {
                    throw UsageError(message: "Missing value for \(flag)")
                }
                options[flag] = value
            default:
                throw UsageError(message: "Unexpected argument \(flag)")
            }
        }

        func required(_ flag: String) throws -> String {
            guard let value = options.removeValue(forKey: flag),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UsageError(message: "Missing value for \(flag)")
            }
            return value
        }

        let command: Command
        switch name {
        case "reply":
            command = try .reply(thread: required("--thread"), text: required("--text"),
                                 key: options.removeValue(forKey: "--key"))
        case "done":
            command = try .done(thread: required("--thread"), text: options.removeValue(forKey: "--text"),
                                key: options.removeValue(forKey: "--key"))
        case "rename":
            command = try .rename(thread: required("--thread"), title: required("--title"))
        case "send":
            command = try .send(thread: options.removeValue(forKey: "--thread"), text: required("--text"))
        case "hooks":
            command = .hooks(write: options.removeValue(forKey: "--write") != nil)
        case "instructions":
            command = .instructions
        default:
            throw UsageError(message: "Unknown command \(name)")
        }
        let profileId = try required("--dori")
        if let flag = options.keys.sorted().first {
            throw UsageError(message: "\(name) does not accept \(flag)")
        }
        return (profileId, command)
    }
}
