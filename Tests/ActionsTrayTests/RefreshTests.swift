import Foundation
import Testing
@testable import ActionsTray

struct RefreshTests {
    @Test func retryAfterTakesPriority() throws {
        let now = Date()
        let client = GitHubClient(token: "fixture")
        let response = try #require(HTTPURLResponse(
            url: URL(string: "https://api.github.com")!, statusCode: 403, httpVersion: nil,
            headerFields: ["Retry-After": "123", "X-RateLimit-Reset": "0"]
        ))
        do {
            try client.check(response, now: now)
            Issue.record("Expected rate limiting")
        } catch GitHubClient.APIError.rateLimited(let reset) {
            #expect(reset == now.addingTimeInterval(123))
        }
    }
}

private actor FixtureAPI {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: Reply...) { self.replies = replies }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        let reply = replies.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                       httpVersion: nil, headerFields: reply.headers)!
        return (Data(reply.body.utf8), response)
    }

    nonisolated var client: GitHubClient {
        GitHubClient(token: "fixture") { try await self.send($0) }
    }
}

private func runJSON(_ id: Int, status: String = "completed", pull: Int? = nil) -> String {
    let pulls = pull.map { "{\"id\":\($0)}" } ?? ""
    return """
    {"id":\(id),"display_title":"test","head_branch":"main","event":"push",
    "status":"\(status)","conclusion":"success","html_url":"https://github.com/acme/demo",
    "run_number":\(id),"workflow_id":1,"created_at":"2026-01-01T00:00:00Z",
    "updated_at":"2026-01-01T00:01:00Z","pull_requests":[\(pulls)],
    "repository":{"full_name":"acme/demo"}}
    """
}

private func page(_ runs: String...) -> String {
    "{\"workflow_runs\":[\(runs.joined(separator: ","))]}"
}

@MainActor
final class StoreTests {
    private let key = UUID().uuidString
    private let repo = "acme/demo"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: key))
        defaults.set([repo], forKey: "repos")
    }

    deinit { UserDefaults.standard.removePersistentDomain(forName: key) }

    @Test func failedRefreshKeepsCachedRunsAndTimestampUntilRevalidated() async throws {
        let api = FixtureAPI(
            .init(headers: ["ETag": "first"], body: page(runJSON(1))),
            .init(status: 503), .init(status: 304)
        )
        let store = RunStore(defaults: defaults, client: api.client)
        await store.refresh()
        let last = try #require(store.lastRefresh)
        #expect(store.overall == .success)
        #expect(store.nextDelay(now: last) == 30)

        await store.refresh()
        #expect(store.overall == nil)
        #expect(store.isStale)
        #expect(store.lastRefresh == last)
        #expect(store.filteredRuns(for: "acme/demo").map(\.id) == [1])
        await store.refresh(.timer)
        #expect(await api.requests.count == 2)

        await store.refresh()
        #expect(!store.isStale)
        #expect(store.overall == .success)
        #expect(await api.requests.last?.value(forHTTPHeaderField: "If-None-Match") == "first")
    }

    @Test func activePollingYieldsToRateLimitEvenOnManualRefresh() async throws {
        let api = FixtureAPI(.init(body: page(runJSON(1, status: "queued"))),
                             .init(status: 429, headers: ["Retry-After": "120"]))
        let store = RunStore(defaults: defaults, client: api.client)
        await store.refresh()
        #expect(store.overall == .running)
        let last = try #require(store.lastRefresh)
        #expect(store.nextDelay(now: last) == 5)
        await store.refresh()
        #expect(store.isStale)
        #expect(store.nextDelay() > 115)
        await store.refresh()
        #expect(await api.requests.count == 2)
    }

    @Test func wakeInvalidatesPreviousSuccessUntilRevalidated() async throws {
        let api = FixtureAPI(.init(body: page(runJSON(1))), .init(status: 304))
        let store = RunStore(defaults: defaults, client: api.client)
        await store.refresh()
        #expect(store.overall == .success)
        store.wake()
        #expect(store.isStale)
        #expect(store.overall == nil)
        await store.refresh()
        #expect(!store.isStale)
    }

    @Test func filterPersistsAffectsTrayAndClearsOnRemoval() async throws {
        let api = FixtureAPI(.init(body: page(runJSON(1, status: "queued"))))
        let store = RunStore(defaults: defaults, client: api.client)
        await store.refresh()
        let filter = RunFilter(branch: "other")
        store.setFilter(filter, for: repo)
        #expect(store.activeCount == 0)
        #expect(store.overall == nil)
        #expect(RunStore(defaults: defaults).filter(for: repo) == filter)
        store.removeRepository(repo)
        #expect(RunStore(defaults: defaults).filter(for: repo).isEmpty)
    }

    @Test func actionErrorsSurvivePollingUntilManualRefresh() async throws {
        let api = FixtureAPI(.init(body: page(runJSON(1, status: "queued"))), .init(status: 403),
                             .init(status: 304), .init(status: 304))
        let store = RunStore(defaults: defaults, client: api.client)
        await store.refresh()
        let run = try #require(store.filteredRuns(for: repo).first)
        await store.cancel(run, repo: repo)
        await store.refresh(.restart)
        #expect(store.states[repo]?.actionError != nil)
        #expect(!store.isStale)
        await store.refresh()
        #expect(store.states[repo]?.actionError == nil)
    }

    @Test func partialOutageCannotShowSuccess() async throws {
        defaults.set([repo, "acme/other"], forKey: "repos")
        let client = GitHubClient(token: "fixture") { request in
            let url = try #require(request.url)
            let status = url.path.contains("/other/") ? 503 : 200
            let response = try #require(HTTPURLResponse(url: url, statusCode: status,
                                                        httpVersion: nil, headerFields: nil))
            return (Data(page(runJSON(1)).utf8), response)
        }
        let store = RunStore(defaults: defaults, client: client)
        await store.refresh()
        #expect(store.isStale)
        #expect(store.lastRefresh == nil)
        #expect(store.overall == nil)
        #expect(store.filteredRuns(for: repo).first?.state == .success)
        #expect(store.states["acme/other"]?.error != nil)
    }
}

extension RefreshTests {
    @Test func olderApprovalsArePaginatedAndFollowedOnUnchangedFirstPage() async throws {
        let next = ["Link": "<https://api.github.com/next>; rel=\"next\""]
        let api = FixtureAPI(
            .init(headers: next, body: page(runJSON(10))),
            .init(body: page()), .init(body: page()), .init(body: page()),
            .init(headers: next, body: page(runJSON(2, status: "waiting"))),
            .init(body: page(runJSON(1, status: "waiting"))), .init(body: page()),
            .init(body: page()), .init(status: 304),
            .init(body: page(runJSON(1, status: "waiting"))), .init(body: runJSON(2))
        )
        let first = try await api.client.snapshot(repo: "acme/demo", previous: RunSnapshot())
        #expect(first.runs.map(\.id) == [10, 2, 1])
        let updated = try await api.client.snapshot(repo: "acme/demo", previous: first)
        #expect(updated.runs.filter(\.isPending).map(\.id) == [1])
        let requests = await api.requests
        #expect(requests[5].url?.query?.contains("status=waiting&per_page=100&page=2") == true)
        #expect(requests.last?.url?.path.hasSuffix("/runs/2") == true)
    }

    @Test func displacedFailurePersistsUntilItsOwnBranchRecovers() async throws {
        let next = ["Link": "<https://api.github.com/next>; rel=\"next\""]
        let other = runJSON(10).replacingOccurrences(of: "main", with: "docs")
        let failure = runJSON(1).replacingOccurrences(of: "success", with: "failure")
        let api = FixtureAPI(
            .init(headers: next, body: page(other)), .init(body: page()), .init(body: failure),
            .init(headers: next, body: page(other)),
            .init(headers: next, body: page(runJSON(11), other))
        )
        let running = try GitHubClient.decoder().decode(WorkflowRun.self, from: Data(runJSON(1, status: "queued").utf8))
        let previous = RunSnapshot(recent: [running], hasMore: true, lastScan: .now)
        let failed = try await api.client.snapshot(repo: "acme/demo", previous: previous)
        #expect(failed.older.first?.state == .failure)
        let unchanged = try await api.client.snapshot(repo: "acme/demo", previous: failed)
        #expect(unchanged.older.first?.state == .failure)
        let recovered = try await api.client.snapshot(repo: "acme/demo", previous: unchanged)
        #expect(recovered.older.isEmpty)
    }

    @Test func myWorkResolvesPullAuthorsOnlyWhenNeeded() async throws {
        let api = FixtureAPI(
            .init(body: page(runJSON(3, pull: 91), runJSON(4, pull: 92))),
            .init(body: #"{"login":"test"}"#),
            .init(body: #"[{"id":91,"user":{"login":"Test"}},{"id":92,"user":{"login":"other"}}]"#),
            .init(status: 304)
        )
        var state = RepoState()
        try await state.refresh(client: api.client, repo: "acme/demo", myWork: true)
        #expect(state.filtered(by: RunFilter(myWork: true)).map(\.id) == [3])
        try await state.refresh(client: api.client, repo: "acme/demo", myWork: true)
        #expect(await api.requests.count == 4)
    }

    @Test func backoffIsCappedAndResetsAfterSuccess() async throws {
        let now = Date()
        var state = RepoState()
        for delay in [10, 20, 40, 80, 160, 300, 300] {
            state.recordFailure(URLError(.notConnectedToInternet), now: now)
            #expect(state.retryAt == now.addingTimeInterval(TimeInterval(delay)))
        }
        let api = FixtureAPI(.init(body: page()))
        try await state.refresh(client: api.client, repo: "acme/demo", myWork: false)
        #expect(state.retryAt == nil)
        state.recordFailure(URLError(.notConnectedToInternet), now: now)
        #expect(state.retryAt == now.addingTimeInterval(10))
    }
}
