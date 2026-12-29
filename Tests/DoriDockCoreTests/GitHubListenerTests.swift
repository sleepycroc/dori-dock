import XCTest
@testable import DoriDockCore

private actor PollSchedule {
    var delays: [Int] = []
    func advance(_ seconds: Int, fixture: PullFixture, page: String) async throws {
        delays.append(seconds)
        switch delays.count {
        case 1: break
        case 2: await fixture.page(page)
        case 3: await fixture.page(status: 500)
        default: throw CancellationError()
        }
    }
}

extension GitHubSourceTests {
    func testListenerRetriesAndResetsWithoutWaiting() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule()])
        let schedule = PollSchedule()
        let stamp = now, page = "[\(pull())]", api = fixture
        await api.page(status: 500)
        await source.listen(now: { stamp }) { delay in
            try await schedule.advance(delay, fixture: api, page: page)
        }
        let delays = await schedule.delays
        XCTAssertEqual(delays, [1, 2, 60, 1])
        XCTAssertEqual(try store.threads().first?.createdAt, stamp)
    }

    func testCLIRequiresOnceOnlyForPoll() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule()])
        let cli = DockCLI(paths: paths)
        for args in [["poll"], ["poll", "--once", "--once"], ["listen", "--once"], ["status", "--once"]] {
            let response = await cli.execute(["github"] + args + ["--dori", "qa"], githubTransport: fixture)
            XCTAssertEqual(response.exitCode, 64)
        }
        await fixture.page("[\(pull())]")
        let result = await cli.execute(["github", "poll", "--dori", "qa", "--once"], githubTransport: fixture)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout + result.stderr, "")
        XCTAssertEqual(try store.threads().map(\.title), ["o/a#7"])
        let requests = await fixture.requests
        XCTAssertEqual(requests.count, 1)
    }
}
