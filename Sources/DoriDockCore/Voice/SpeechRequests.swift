import Foundation

public enum TranscriptionError: LocalizedError, Equatable {
    case invalidResponse
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "The transcription server returned an invalid response."
        case .server(let message): message
        }
    }
}

public struct SpeechServerError: LocalizedError, Decodable, Sendable {
    private struct Envelope: Decodable { let error: SpeechServerError }
    let message: String

    public var errorDescription: String? { message }

    public static func parse(_ data: Data, status: Int) -> Self {
        if let failure = try? JSONDecoder().decode(Envelope.self, from: data),
           !failure.error.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return failure.error
        }
        return Self(message: "Speech server returned HTTP \(status).")
    }
}

public struct TranscriptionResponse: Decodable, Sendable {
    public let text: String

    private enum CodingKeys: CodingKey { case text, error }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let failure = try values.decodeIfPresent(SpeechServerError.self, forKey: .error) {
            throw TranscriptionError.server(failure.message)
        }
        text = try values.decode(String.self, forKey: .text)
    }

    public static func parse(_ data: Data) throws(TranscriptionError) -> String {
        do {
            return try JSONDecoder().decode(Self.self, from: data).text
        } catch let error as TranscriptionError {
            throw error
        } catch {
            throw .invalidResponse
        }
    }
}

extension SpeechServer {
    private func request(endpoint: String, apiKey: String?) throws -> URLRequest {
        let url = try validatedURL().appending(path: "audio").appending(component: endpoint)
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    public func transcriptionRequest(wav: Data, locale: String, apiKey: String? = nil) throws -> URLRequest {
        var request = try request(endpoint: "transcriptions", apiKey: apiKey)
        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func append(_ line: String) {
            body.append(contentsOf: (line + "\r\n").utf8)
        }
        append("--\(boundary)")
        append(#"Content-Disposition: form-data; name="file"; filename="speech.wav""#)
        append("Content-Type: audio/wav")
        append("")
        body.append(wav)
        append("")
        let language = Locale(identifier: locale).language.languageCode?.identifier ?? ""
        for (name, value) in [("model", model), ("language", language), ("response_format", "json")] {
            append("--\(boundary)")
            append("Content-Disposition: form-data; name=\"\(name)\"")
            append("")
            append(value)
        }
        append("--\(boundary)--")
        request.httpBody = body
        return request
    }

    public func speechRequest(input: String, apiKey: String? = nil) throws -> URLRequest {
        var request = try request(endpoint: "speech", apiKey: apiKey)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["model": model, "input": input, "response_format": "wav"]
        if !voice.isEmpty { body["voice"] = voice }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }
}
