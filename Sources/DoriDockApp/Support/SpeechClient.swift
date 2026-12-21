import DoriDockCore
import Foundation

final class SpeechClient: NSObject, URLSessionTaskDelegate {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForResource = 90
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    static func send(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request, delegate: SpeechClient())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw SpeechServerError.parse(data, status: http.statusCode)
        }
        return data
    }

    // Never forward recordings or reply text to a redirect target.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
