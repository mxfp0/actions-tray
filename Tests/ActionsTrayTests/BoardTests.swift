import Foundation
import Testing
@testable import ActionsTray

struct BoardTests {
    @Test
    func keepsAllPendingAndAttentionOutsideRecentLimit() {
        let running = (1...10).map { run($0, status: "in_progress") }
        let approvals = (11...20).map { run($0, status: "waiting") }
        let completed = (21...30).map { run($0, branch: "branch-\($0)") }
        let failed = run(31, branch: "broken", conclusion: "failure")
        let closed = run(32, branch: "closed", event: "pull_request")
        let board = RunBoard(running + approvals + completed + [failed, closed])

        #expect(board.active.map(\.id) == Array((1...10).reversed()))
        #expect(board.attention.map(\.id) == [31] + Array((11...20).reversed()))
        #expect(board.recent.map(\.id) == Array((23...30).reversed()))
        #expect(board.history.map(\.id) == [22, 21])
    }

    @Test
    func keepsNewestCompletedForEachWorkflowBranchAndFork() {
        let olderFailed = run(1, conclusion: "failure")
        let latestMain = run(2)
        let queued = run(3, status: "queued")
        let latestBranch = run(4, branch: "feature")
        let otherWorkflow = run(5, workflowID: 2)
        let forkPullRequest = run(6, event: "pull_request", headRepository: "fork/repo")
        let closed = run(7, event: "pull_request")
        let runs = [olderFailed, closed, forkPullRequest, otherWorkflow, latestMain, queued, latestBranch]

        #expect(runs.boardRuns().map(\.id) == [6, 5, 4, 3, 2])
        let board = RunBoard(runs)
        #expect(board.attention.isEmpty)
        #expect(board.history.map(\.id) == [1])
    }

    @Test
    func preservesPendingRunsFromClosedPullRequests() {
        let completed = run(1, conclusion: "success", event: "pull_request")
        let queued = run(2, status: "queued", event: "pull_request")
        let waiting = run(3, status: "waiting", event: "pull_request")

        #expect([completed, queued, waiting].boardRuns().map(\.id) == [3, 2])
    }

    @Test
    func combinesFiltersAndMatchesMyWorkByActorOrPullRequest() throws {
        let selected = RunFilter(branch: "main", workflowID: 1, author: "alice", myWork: true)
        let encoded = try JSONEncoder().encode(selected)
        #expect(try JSONDecoder().decode(RunFilter.self, from: encoded) == selected)
        #expect(RunFilter().isEmpty)

        let myRun = run(1, author: "ALICE")
        let myPullRequest = run(2, author: "ALICE", pullRequests: [4])
        let otherAuthor = run(3, author: "bob", pullRequests: [4])
        let otherBranch = run(4, branch: "feature", author: "alice")
        let otherWorkflow = run(5, workflowID: 2, author: "alice")

        #expect(selected.matches(myRun, login: "Alice", myPullRequests: []))
        #expect(selected.matches(myPullRequest, login: "me", myPullRequests: [4]))
        #expect(!selected.matches(otherAuthor, login: "me", myPullRequests: [4]))
        #expect(!selected.matches(otherBranch, login: "Alice", myPullRequests: []))
        #expect(!selected.matches(otherWorkflow, login: "Alice", myPullRequests: []))
        #expect(!selected.matches(myRun, login: nil, myPullRequests: []))
    }

    private func run(
        _ id: Int,
        branch: String = "main",
        workflowID: Int = 1,
        status: String = "completed",
        conclusion: String? = "success",
        event: String = "push",
        headRepository: String = "owner/repo",
        author: String? = nil,
        pullRequests: [Int] = []
    ) -> WorkflowRun {
        let createdAt = Date(timeIntervalSince1970: Double(id))
        return WorkflowRun(
            id: id, name: "CI", displayTitle: "Check changes", headBranch: branch, event: event,
            status: status, conclusion: conclusion, htmlUrl: URL(string: "https://github.com/owner/repo/actions/runs/\(id)")!,
            runNumber: id, workflowId: workflowID, createdAt: createdAt, updatedAt: createdAt, runStartedAt: nil,
            actor: author.map(WorkflowRun.Actor.init(login:)), pullRequests: pullRequests.map(WorkflowRun.Reference.init(id:)),
            repository: .init(fullName: "owner/repo"), headRepository: .init(fullName: headRepository)
        )
    }
}
