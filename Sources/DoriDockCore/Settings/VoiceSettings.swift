import Foundation

public struct VoiceSettings: Codable, Equatable, Sendable {
    public var autoSend: Bool
    public var speakReplies: Bool
    public var recognition: SpeechEngine
    public var speech: SpeechEngine

    public init(
        autoSend: Bool = true, speakReplies: Bool = true,
        recognition: SpeechEngine = .system, speech: SpeechEngine = .system
    ) {
        self.autoSend = autoSend
        self.speakReplies = speakReplies
        self.recognition = recognition
        self.speech = speech
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        autoSend = try values.decodeIfPresent(Bool.self, forKey: .autoSend) ?? autoSend
        speakReplies = try values.decodeIfPresent(Bool.self, forKey: .speakReplies) ?? speakReplies
        recognition = try values.decodeIfPresent(SpeechEngine.self, forKey: .recognition) ?? recognition
        speech = try values.decodeIfPresent(SpeechEngine.self, forKey: .speech) ?? speech
    }
}

public enum SpeechEngine: Codable, Equatable, Sendable {
    case system
    case server(SpeechServer)

    private enum CodingKeys: CodingKey { case type, server }
    private enum Kind: String, Codable { case system, server }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Kind.self, forKey: .type) {
        case .system: self = .system
        case .server: self = .server(try values.decode(SpeechServer.self, forKey: .server))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .system:
            try values.encode(Kind.system, forKey: .type)
        case .server(let server):
            try values.encode(Kind.server, forKey: .type)
            try values.encode(server, forKey: .server)
        }
    }
}

public struct SpeechServer: Codable, Equatable, Sendable {
    public var baseURL: String
    public var model: String
    public var voice: String

    public init(baseURL: String, model: String, voice: String = "") {
        self.baseURL = baseURL
        self.model = model
        self.voice = voice
    }

    func validatedURL() throws -> URL {
        guard let url = URL(string: baseURL, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty,
              url.user() == nil, url.password() == nil, url.query() == nil, url.fragment() == nil else {
            throw SettingsValidationError.invalidSpeechURL
        }
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsValidationError.emptySpeechModel
        }
        return url
    }
}
