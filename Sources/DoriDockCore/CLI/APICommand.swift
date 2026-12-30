import Foundation

enum APICommand {
    case version, profiles
    case views(String)
    case threads(String, String, ThreadStatus?)
    case messages(String, String, before: String?, limit: Int)
    case send(String, APISend)
    case markSeen(String, String)
    case watch(String, TimeInterval)

    init(_ arguments: ArraySlice<String>) throws {
        guard let name = arguments.first else { throw UsageError(message: "Missing API command") }
        var options: [String: String] = [:]
        var files: [PendingAttachment] = []
        var tokens = arguments.dropFirst().makeIterator()
        while let flag = tokens.next() {
            guard flag.hasPrefix("--"), options[flag] == nil else {
                throw UsageError(message: "Unexpected or duplicate argument \(flag)")
            }
            guard let value = tokens.next(),
                  ["--text", "--query"].contains(flag) || !value.hasPrefix("--") else {
                throw UsageError(message: "Missing value for \(flag)")
            }
            if flag == "--attach", name == "send", !value.isEmpty {
                files.append(.file(URL(fileURLWithPath: value)))
            } else {
                options[flag] = value
            }
        }
        func take(_ flag: String) -> String? { options.removeValue(forKey: flag) }
        func required(_ flag: String) throws -> String {
            guard let value = take(flag), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UsageError(message: "Missing value for \(flag)")
            }
            return value
        }
        switch name {
        case "version": self = .version
        case "profiles": self = .profiles
        case "views": self = try .views(required("--dori"))
        case "threads":
            let status = try take("--status").map {
                guard let status = ThreadStatus(rawValue: $0) else { throw UsageError(message: "Invalid --status") }
                return status
            }
            self = try .threads(required("--dori"), take("--query") ?? "", status)
        case "messages":
            guard let limit = Int(take("--limit") ?? "200"), limit > 0 else {
                throw UsageError(message: "--limit must be a positive integer")
            }
            self = try .messages(required("--dori"), required("--thread"), before: take("--before"), limit: limit)
        case "send":
            let id = try SendJournal.canonicalID(take("--message-id") ?? UUID().uuidString)
            guard let source = InputSource(rawValue: take("--source") ?? "text"), [.text, .voice].contains(source) else {
                throw UsageError(message: "Expected --source text or voice")
            }
            let text = take("--text") ?? ""
            guard !files.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UsageError(message: "Provide --text or --attach")
            }
            self = try .send(required("--dori"), APISend(
                id: id, thread: take("--thread"), source: source, text: text, attachments: files
            ))
        case "mark-seen": self = try .markSeen(required("--dori"), required("--thread"))
        case "watch":
            guard let interval = Double(take("--interval") ?? "5"), interval.isFinite, interval > 0 else {
                throw UsageError(message: "--interval must be positive")
            }
            self = try .watch(required("--dori"), interval)
        default: throw UsageError(message: "Unknown API command \(name)")
        }
        if let flag = options.keys.sorted().first { throw UsageError(message: "\(name) does not accept \(flag)") }
    }

    func run(paths: DockPaths, omo: OmoClient, emit: (String) -> Void) throws -> String {
        func configuration() throws -> ConversationState {
            var state = ConversationState()
            try state.reload(from: SettingsStore(paths: paths, locations: .init()))
            return state
        }
        func profile(_ id: String) throws -> DoriProfile {
            guard let profile = try configuration().settings.profiles.first(where: { $0.id == id }) else {
                throw SettingsValidationError.unknownProfile(id)
            }
            return profile
        }
        func service(_ id: String) throws -> ThreadService {
            try ThreadService(profile: profile(id), paths: paths, omo: omo)
        }
        switch self {
        case .version: return try APIOutput.line(["app": DoriDock.version])
        case .profiles:
            let state = try configuration()
            let selected = state.selectedProfile?.id
            return try APIOutput.line(["profiles": state.settings.profiles.map { profile -> [String: Any] in
                ["id": profile.id, "name": profile.name, "selected": profile.id == selected]
            }])
        case let .views(id):
            let app = try service(id)
            try app.sync()
            return try APIOutput.line(["views": APIOutput.views(app.blocks, threads: app.store.threads())])
        case let .threads(id, query, status):
            let app = try service(id)
            try app.sync()
            let threads = try app.store.threads().filter {
                (status == nil || status == $0.status) && $0.matches(query)
            }
            let rows = try APIOutput.Rows(app, threads: threads)
            return try APIOutput.line(["threads": threads.map(rows.thread)])
        case let .messages(id, ref, before, limit):
            let app = try service(id)
            let thread = try app.requireThread(ref)
            var history = try app.store.messages(threadId: thread.id)[...]
            if let before {
                guard let end = history.firstIndex(where: { $0.id == before }) else {
                    throw ThreadStoreError.missingMessage(before)
                }
                history = history[..<end]
            }
            let page = history.suffix(limit)
            let hasMore = page.count < history.count
            let copies = try APIOutput.Copies(paths: paths, profile: profile(id))
            return try APIOutput.line([
                "thread": APIOutput.Rows(app, threads: [thread]).thread(thread),
                "messages": page.map { APIOutput.message($0, copies: copies) },
                "hasMore": hasMore, "nextBefore": (hasMore ? page.first?.id : nil) as Any,
                "attachmentsDirectory": copies.directory, "workingDirectory": copies.workingDirectory,
            ])
        case let .markSeen(id, ref):
            let app = try service(id)
            try app.markSeen(threadId: ref)
            return try APIOutput.line(["thread": APIOutput.thread(app.requireThread(ref))])
        case let .send(id, request):
            let app = try service(id)
            let thread = try request.send(using: app)
            return try APIOutput.line([
                "threadId": thread.id, "messageId": request.id, "status": thread.status.rawValue,
            ])
        case let .watch(id, interval):
            try service(id).watch(profileId: id, interval: interval, emit: emit)
            return ""
        }
    }
}
