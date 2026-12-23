import Foundation

struct UsageError: Error {
    let message: String
}

enum Command {
    case reply(thread: String, text: String, key: String?)
    case done(thread: String, text: String?, key: String?)
    case rename(thread: String, title: String)
    case send(thread: String?, text: String, mode: LeadSendMode?)
    case history(thread: String, limit: Int)
    case hooks(write: Bool)
    case instructions
    case inbound(once: Bool)

    static let help = """
    dori-dock \(DoriDock.version)
    Usage: dori-dock <command> [options]

      reply --dori ID --thread REF --text T [--key K]
      done --dori ID --thread REF [--text T] [--key K]
      rename --dori ID --thread REF --title T
      send --dori ID [--thread REF] --text T [--mode steer|follow-up]
      history --dori ID --thread REF [--limit N]
      hooks --dori ID [--write]
      instructions --dori ID
      inbound --dori ID [--once]
      --help
      --version

    REF is dock:<id> or <id>. Send prints the thread ID.
    --mode overrides the profile's send mode and needs omo thread delivery.
    --thread none skips an unlinked lane with a note on stderr and exits successfully.
    History prints the latest N messages (default 50), oldest first, one per line, and changes nothing.
    Hooks prints JSON unless --write is given, then prints the backup path if created.
    Inbound prints each new INBOUND line from the inbound file and remembers where it stopped; --once prints what is new and exits.
    """

    static func parse(_ arguments: [String]) throws -> (profileId: String, command: Command) {
        guard let name = arguments.first else { throw UsageError(message: "Missing command") }
        var options: [String: String] = [:]
        var tokens = arguments.dropFirst().makeIterator()
        while let flag = tokens.next() {
            guard options[flag] == nil else { throw UsageError(message: "Duplicate option \(flag)") }
            switch flag {
            case "--write", "--once":
                options[flag] = ""
            case "--dori", "--thread", "--text", "--key", "--title", "--mode", "--limit":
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

        func value(for flag: String) throws -> String? {
            guard let value = options.removeValue(forKey: flag) else { return nil }
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UsageError(message: "\(flag) must not be empty")
            }
            return value
        }

        func required(_ flag: String) throws -> String {
            guard let value = try value(for: flag) else {
                throw UsageError(message: "Missing value for \(flag)")
            }
            return value
        }

        func laneKey() -> String? {
            guard let key = options.removeValue(forKey: "--key"),
                  !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return key
        }

        let command: Command
        switch name {
        case "reply":
            command = try .reply(thread: required("--thread"), text: required("--text"), key: laneKey())
        case "done":
            command = try .done(thread: required("--thread"), text: value(for: "--text"), key: laneKey())
        case "rename":
            command = try .rename(thread: required("--thread"), title: required("--title"))
        case "send":
            let mode = try value(for: "--mode").map { raw in
                guard let mode = LeadSendMode(rawValue: raw) else {
                    throw UsageError(message: "--mode must be steer or follow-up")
                }
                return mode
            }
            command = try .send(thread: value(for: "--thread"), text: required("--text"), mode: mode)
        case "history":
            let limit = try value(for: "--limit").map { raw in
                guard let limit = Int(raw), limit > 0 else {
                    throw UsageError(message: "--limit must be a positive integer")
                }
                return limit
            }
            command = try .history(thread: required("--thread"), limit: limit ?? 50)
        case "hooks":
            command = .hooks(write: options.removeValue(forKey: "--write") != nil)
        case "instructions":
            command = .instructions
        case "inbound":
            command = .inbound(once: options.removeValue(forKey: "--once") != nil)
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
