import Foundation

struct RepoState: Sendable {
    var snapshot = RunSnapshot()
    var runs: [WorkflowRun] { snapshot.runs }
    var error: String?
    var actionError: String?
    var lastSuccess: Date?
    var retryAt: Date?
    private var retryDelay: TimeInterval = 5
    private var login: String?
    private var checkedPulls = Set<Int>()
    private var myPulls = Set<Int>()

    func filtered(by filter: RunFilter) -> [WorkflowRun] {
        runs.filter { filter.matches($0, login: login, myPullRequests: myPulls) }
    }

    mutating func refresh(client: GitHubClient, repo: String, myWork: Bool) async throws {
        let next = try await client.snapshot(repo: repo, previous: snapshot)
        if myWork {
            if login == nil { login = try await client.currentLogin() }
            let ids = Set(next.runs.flatMap { $0.pullRequests.map(\.id) })
            if let login, !ids.isSubset(of: checkedPulls) {
                do {
                    myPulls = try await client.myPullRequests(repo: repo, login: login)
                } catch GitHubClient.APIError.forbidden {
                    throw GitHubClient.APIError.pullRequestAccess
                }
            }
            checkedPulls = ids
        }
        snapshot = next
        lastSuccess = .now
        error = nil
        retryDelay = 5
        retryAt = nil
    }

    mutating func recordFailure(_ failure: Error, now: Date = .now) {
        error = failure.localizedDescription
        retryDelay = min(300, retryDelay * 2)
        retryAt = now.addingTimeInterval(retryDelay)
    }
}
