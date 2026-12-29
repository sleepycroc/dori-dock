import Foundation

public enum SlackStatus: Sendable, Equatable {
    case connecting, connected, error(String)
}

public struct SlackBridge: Sendable {
    private let account: SlackAccount
    private let api: SlackAPI

    public init(account: SlackAccount, api: SlackAPI = SlackAPI()) {
        self.account = account
        self.api = api
    }

    public func listen(status: @escaping @Sendable (SlackStatus) async -> Void) async {
        var delay = 1
        while !Task.isCancelled {
            await status(.connecting)
            let started = ContinuousClock.now
            do {
                let service = try await SlackService(account: account, api: api, status: status)
                try await account.checkApp(service.identity, api: api) { socket in
                    try account.bind(service.identity)
                    await status(.connected)
                    try await SocketModeClient(service: service).run(socket)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await status(.error(SlackError.report(error)))
            }
            if started.duration(to: .now) > .seconds(60) { delay = 1 }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 60)
        }
    }
}

struct SocketEnvelope: Decodable {
    struct Connection: Decodable { let appId: String? }
    struct Payload: Decodable {
        let teamId, apiAppId: String?
        let event: SlackEvent?
    }
    let type: String
    let envelopeId: String?
    let connectionInfo: Connection?
    let payload: Payload?

    func event(for identity: SlackAccount.Identity) -> SlackEvent? {
        guard type == "events_api", let payload, payload.teamId == identity.team,
              payload.apiAppId == nil || payload.apiAppId == identity.verified.appId else { return nil }
        return payload.event
    }
}

struct SocketModeClient {
    let service: SlackService
    private enum Input: Sendable { case event(SlackEvent), changed }

    static func connect(url: URL, appId: String,
                        listen: (@Sendable (URLSessionWebSocketTask) async throws -> Void)?) async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let socket = session.webSocketTask(with: url)
        socket.resume()
        try await withTaskCancellationHandler {
            defer { socket.cancel(with: .goingAway, reason: nil) }
            let hello = try await receive(socket)
            guard hello.type == "hello" else { throw SlackError.invalidResponse }
            guard hello.connectionInfo?.appId == appId else { throw SlackError.identityMismatch }
            try await listen?(socket)
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    func run(_ socket: URLSessionWebSocketTask) async throws {
        // Keep reading and acknowledging while history, users.info or omo is slow.
        let (events, queue) = AsyncStream<Input>.makeStream(bufferingPolicy: .bufferingOldest(512))
        let observer = try StoreNotifier.observe(profileId: service.account.profile.id, queue: .global()) {
            queue.yield(.changed)
        }
        defer { observer.cancel() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                defer { queue.finish() }
                while !Task.isCancelled {
                    let envelope = try await Self.receive(socket)
                    if envelope.type == "disconnect" { break }
                    if let event = envelope.event(for: service.identity) {
                        guard case .enqueued = queue.yield(.event(event)) else { throw SlackError.connection }
                    }
                    if let id = envelope.envelopeId {
                        let data = try JSONEncoder().encode(["envelope_id": id])
                        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
                    }
                }
            }
            group.addTask {
                defer { socket.cancel(with: .goingAway, reason: nil) }
                try await service.catchUp()
                try await service.mirrorReplies()
                for await event in events {
                    try Task.checkCancellation()
                    if case .event(let message) = event { try await service.ingest(message) }
                    try await service.mirrorReplies()
                }
            }
            while try await group.next() != nil {}
        }
    }

    private static func receive(_ socket: URLSessionWebSocketTask) async throws -> SocketEnvelope {
        let data: Data
        switch try await socket.receive() {
        case .data(let bytes): data = bytes
        case .string(let text): data = Data(text.utf8)
        @unknown default: throw SlackError.invalidResponse
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(SocketEnvelope.self, from: data)
    }
}
