import Foundation

public struct UsageError: LocalizedError, Equatable, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}

enum Command {
    case reply(thread: String, text: String, title: String?, key: String?)
    case done(thread: String, text: String?, key: String?)
    case rename(thread: String, title: String)
    case send(thread: String?, text: String)
    case history(thread: String, limit: Int)
    case hooks(write: Bool)
    case instructions
    case inbound(once: Bool)

    static let help = """
    dori-dock \(DoriDock.version)
    Usage: dori-dock <command> [options]

      reply --dori ID --thread REF --text T [--title T] [--key K]
      done --dori ID --thread REF [--text T] [--key K]
      rename --dori ID --thread REF --title T
      send --dori ID [--thread REF] --text T
      history --dori ID --thread REF [--limit N]
      hooks --dori ID [--write]
      instructions --dori ID
      inbound --dori ID [--once]
      --help
      --version

    Phone:
      phone status
      phone pair [--dev]
      phone devices
      phone revoke <id-or-prefix>
      phone install
      phone uninstall [--purge] (purge deletes phone data and shared files)

    GitHub:
      github connect --dori ID --login LOGIN (token from stdin only)
      github disconnect --dori ID
      github status --dori ID
      github poll --dori ID --once
      github listen --dori ID

    Rules and views:
      rule|view|status list --dori ID [--json]
      rule draft --dori ID --thread REF (add|edit|remove|enable|disable) [--rule R] [--name N]
        [--when K] [--sender S]... [--origin O]... [--requester owner|other] [--action A] [--placement P] [--does TEXT]
        K: \(DockEventKind.allCases.map(\.rawValue).joined(separator: "|"))
        A: notifyOnly|todo|summarize|watch|reply|workNow. P: original|slackDori|newConversation.
      view draft --dori ID --thread REF (add|rename|remove|edit|move) [--view V] [--name N] [--position N (1-based)]
        [--placement main|slackDori]... [--status working|waiting|done|custom:ID]... [--source dock|slack|github]...
        [--label L]... [--days N] [--group-by PREFIX]
      status draft --dori ID --thread REF (add|rename|remove) [--status S] [--name N]
      rule|view|status confirm --dori ID --thread REF --draft D (after a newer owner approval)
      thread status --dori ID --thread REF --set ID|none
      thread placement --dori ID --thread REF --set main|slackDori

    Slack (create an app-level token with connections:write separately):
      slack reply --dori ID --thread REF --text T [--todo T] [--as-owner] [--work-type TYPE]
      slack post --dori ID --thread REF --channel <#name|C/G/D/U ID> --text T [--as-owner]
      slack posts --dori ID [--thread REF] [--limit N]
      slack edit --dori ID --thread REF (--post POST_ID | --channel ID --ts TS) --text T
      slack settings --dori ID [--thread REF --set key=value,...]
      slack settings --dori ID --thread REF confirm --draft DRAFT_ID
        on|off: owner-dm, owner-app-mention, owner-untagged, post-first, edit-own, receipt, settings-from-slack, send-as-owner
        who=everyone|members-and-guests|members, read=invited-and-dm|invited|public, requests-default=now|todo|decline
        request-person:ID, request-channel:ID or request-channel:#name, request-type:TYPE = now|todo|decline|default
        TYPE: code|merge-deploy|lane|message|settings|other. Slack owner changes require a newer confirmation.
      slack todo-done --dori ID --thread REF --todo TODO_ID
      slack read --dori ID --channel <#name|ID> [--thread TS] [--limit N]
      slack policy --dori ID [--thread REF]
      slack mode --dori ID list | show ID | templates
      slack mode --dori ID draft --thread REF [--mode-id ID]
        [--from-template ID | --name NAME --situation ownerMention|appMention|threadFollowUp|directMessage|anySlack --when T --does T]
        [--channels, --channel-reply, --reply, --lookup, --handoff, --draft-needs-ok, --stay-out, --answer-once as below]
      slack mode --dori ID confirm --thread REF --draft DRAFT_ID
      slack mode --dori ID enable|disable|remove ID --thread REF
      slack mode --dori ID export ID --out PATH
      slack mode --dori ID import --file PATH --thread REF
      Use an owner thread. Enable, disable and remove print a pending draft (exit 64), not a saved change.
      Show the draft and run confirm with its id only after a new owner approval in that thread.
      Imports start disabled. Request and confirm enable in the importing thread.
      slack mention --dori ID [--thread REF] (changes require an owner thread)
        --enabled, --channels and --groups apply immediately only in dock. Other changes print a pending draft (exit 64).
        After owner approval use slack mode confirm --dori ID --thread REF --draft DRAFT_ID.
        [--enabled on|off] [--channels all|#name,CID,GID] [--channel-reply #name=notify|answer|default,...]
        [--groups none|here,channel,SID,@handle] [--reply notify|answer] [--lookup known|search]
        [--handoff pass|analyze|draft] [--draft-needs-ok on|off] [--stay-out on|off]
        [--answer-once on|off] [--rules TEXT | --clear-rules]
      slack status --dori ID
      slack token --dori ID --kind bot|app|user [--remove] (token from stdin only)
      slack manifest --dori ID
      slack listen --dori ID

    API for external clients (JSON, additive-only within version 1):
      api version
      api profiles
      api views --dori ID
      api threads --dori ID [--query Q] [--status working|waiting|done]
      api messages --dori ID --thread REF [--limit N] [--before MESSAGE_ID]
      api send --dori ID [--thread REF] [--text T] [--attach PATH]... [--source text|voice] [--message-id UUID]
      api mark-seen --dori ID --thread REF
      api watch --dori ID [--interval SECONDS]
    Use {attach:N} in text for inline files (1-based). Watch streams one JSON object per line.

    REF is dock:<id> or <id>. Send prints the thread ID.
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
            case "--dori", "--thread", "--text", "--key", "--title", "--limit":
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
            command = try .reply(
                thread: required("--thread"), text: required("--text"), title: value(for: "--title"), key: laneKey()
            )
        case "done":
            command = try .done(thread: required("--thread"), text: value(for: "--text"), key: laneKey())
        case "rename":
            command = try .rename(thread: required("--thread"), title: required("--title"))
        case "send":
            command = try .send(thread: value(for: "--thread"), text: required("--text"))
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
