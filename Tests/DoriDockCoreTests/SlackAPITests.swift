import XCTest
@testable import DoriDockCore

private actor RateLimitedTransport: SlackTransport {
    private(set) var requests = 0

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests += 1
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil,
                                                     headerFields: ["Retry-After": "0"]))
        return (Data(), response)
    }
}

final class SlackAPITests: XCTestCase {
    func testPersistentRateLimitRetriesOnce() async throws {
        let transport = RateLimitedTransport()
        do {
            _ = try await SlackAPI(transport: transport).authTest("xoxb-example")
            XCTFail("Expected a rate limit")
        } catch SlackError.api("ratelimited") {
            let requests = await transport.requests
            XCTAssertEqual(requests, 2)
        }
    }
}
