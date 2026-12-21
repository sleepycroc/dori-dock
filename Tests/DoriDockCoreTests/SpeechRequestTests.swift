import DoriDockCore
import Foundation
import Testing

struct SpeechRequestTests {
    @Test func serverFailurePrefersTheProvidedMessage() {
        let data = Data(#"{"error":{"message":"Invalid voice"}}"#.utf8)
        #expect(SpeechServerError.parse(data, status: 400).localizedDescription == "Invalid voice")
    }

    @Test(arguments: ["not JSON", #"{"error":{"message":" "}}"#])
    func missingServerMessageReportsStatus(_ body: String) {
        #expect(SpeechServerError.parse(Data(body.utf8), status: 503).localizedDescription.contains("503"))
    }

    @Test(arguments: ["https://voice.test/api/v1", "https://voice.test/api/v1/"])
    func transcriptionPreservesBasePathAndMultipartBytes(base: String) throws {
        let server = SpeechServer(baseURL: base, model: "listen")
        let wav = Data([0, 255, 13, 10])
        let request = try server.transcriptionRequest(wav: wav, locale: "ko-KR", apiKey: "secret")
        #expect(request.url?.absoluteString == "https://voice.test/api/v1/audio/transcriptions")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 60)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        let contentType = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        let prefix = "multipart/form-data; boundary="
        try #require(contentType.hasPrefix(prefix))
        let boundary = contentType.dropFirst(prefix.count)
        try #require(!boundary.isEmpty)
        let body = try #require(request.httpBody)
        let delimiter = "--\(boundary)"
        let file = "Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\""
        let header = Data("\(delimiter)\r\n\(file)\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        #expect(body.starts(with: header + wav + Data("\r\n".utf8)))
        let parts = String(decoding: body.dropFirst(header.count + wav.count + 2), as: UTF8.self)
            .components(separatedBy: delimiter)
        #expect(parts.first == "")
        #expect(parts.last == "--\r\n")
        #expect(parts.dropFirst().dropLast().sorted() == [
            "\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\nko\r\n",
            "\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nlisten\r\n",
            "\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n",
        ])
    }

    @Test(arguments: ["", "alto"])
    func speechSendsOnlyConfiguredFields(voice: String) throws {
        let server = SpeechServer(baseURL: "http://localhost:9000/", model: "say", voice: voice)
        let request = try server.speechRequest(input: "Hello \"there\"")
        #expect(request.url?.absoluteString == "http://localhost:9000/audio/speech")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        #expect(fields["model"] == "say")
        #expect(fields["input"] == "Hello \"there\"")
        #expect(fields["response_format"] == "wav")
        #expect(fields["voice"] == (voice.isEmpty ? nil : voice))
        #expect(fields.count == (voice.isEmpty ? 3 : 4))
    }

    @Test func emptyKeyIsOmittedAndSpeechAcceptsBearerKey() throws {
        let server = SpeechServer(baseURL: "https://voice.test", model: "voice")
        let recognition = try server.transcriptionRequest(wav: Data(), locale: "en-US", apiKey: "")
        #expect(recognition.value(forHTTPHeaderField: "Authorization") == nil)
        let speech = try server.speechRequest(input: "Hello", apiKey: "token")
        #expect(speech.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    @Test func transcriptionReturnsText() throws {
        let data = Data(#"{"text":"hello","duration":2}"#.utf8)
        #expect(try TranscriptionResponse.parse(data) == "hello")
    }

    @Test func transcriptionPreservesServerError() {
        let data = Data(#"{"error":{"message":"Unknown model"}}"#.utf8)
        #expect(throws: TranscriptionError.server("Unknown model")) { try TranscriptionResponse.parse(data) }
    }

    @Test(arguments: ["{}", "not JSON", #"{"text":42}"#])
    func malformedTranscriptionIsTyped(json: String) {
        #expect(throws: TranscriptionError.invalidResponse) { try TranscriptionResponse.parse(Data(json.utf8)) }
    }
}
