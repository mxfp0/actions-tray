import Foundation

struct WorkflowRun: Decodable, Identifiable, Hashable, Sendable {
    struct Actor: Decodable, Hashable, Sendable {
        let login: String
    }

    struct Reference: Decodable, Hashable, Sendable {
        let id: Int
    }

    struct RepositoryRef: Decodable, Hashable, Sendable {
        let fullName: String
    }

    struct BranchKey: Hashable, Sendable {
        let workflowId: Int
        let headBranch: String?
        let headRepository: String?
    }

    let id: Int
    let name: String?
    let displayTitle: String
    let headBranch: String?
    let event: String
    let status: String?
    let conclusion: String?
    let htmlUrl: URL
    let runNumber: Int
    let workflowId: Int
    let createdAt: Date
    let updatedAt: Date
    let runStartedAt: Date?
    let actor: Actor?
    let pullRequests: [Reference]
    let repository: RepositoryRef
    let headRepository: RepositoryRef?
    var runAttempt: Int? = nil

    var state: RunState { RunState(status: status, conclusion: conclusion) }
    var startedAt: Date { runStartedAt ?? createdAt }
    var workflowName: String { name ?? "Workflow" }
    var isPending: Bool { state.isActive || (state == .actionRequired && status != "completed") }
    var branchKey: BranchKey {
        BranchKey(workflowId: workflowId, headBranch: headBranch, headRepository: headRepository?.fullName.lowercased())
    }

    /// GitHub lists only open pull requests on a run, so an empty list means the PR was merged or closed.
    /// Fork PRs never list theirs, so they can't be told apart and are kept.
    var belongsToClosedPullRequest: Bool {
        event.hasPrefix("pull_request") && pullRequests.isEmpty && headRepository == repository
    }
}

struct RunsPage: Decodable, Sendable {
    let workflowRuns: [WorkflowRun]
}

struct Repository: Decodable, Sendable {
    let fullName: String
}

enum RunState: Sendable {
    case queued, running, success, failure, cancelled, skipped, actionRequired

    init(status: String?, conclusion: String?) {
        switch status {
        case "completed":
            switch conclusion {
            case "success": self = .success
            case "failure", "timed_out", "startup_failure": self = .failure
            case "cancelled": self = .cancelled
            case "action_required": self = .actionRequired
            default: self = .skipped
            }
        case "in_progress": self = .running
        case "waiting", "action_required": self = .actionRequired
        default: self = .queued
        }
    }

    var isActive: Bool { self == .queued || self == .running }
}

extension [WorkflowRun] {
    func boardRuns() -> [WorkflowRun] {
        var seenBranches = Set<WorkflowRun.BranchKey>()
        return boardHistory().filter { run in
            run.isPending || seenBranches.insert(run.branchKey).inserted
        }
    }

    func boardHistory() -> [WorkflowRun] {
        filter { $0.isPending || !$0.belongsToClosedPullRequest }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }
}

struct RunBoard {
    let attention: [WorkflowRun]
    let active: [WorkflowRun]
    let recent: [WorkflowRun]
    let history: [WorkflowRun]

    init(_ runs: [WorkflowRun], recentLimit: Int = 8) {
        let board = runs.boardRuns()
        attention = board.filter { $0.state == .failure || $0.state == .actionRequired }
        active = board.filter(\.state.isActive)
        recent = Array(board.lazy.filter {
            !$0.isPending && $0.state != .failure && $0.state != .actionRequired
        }.prefix(recentLimit))

        let visible = Set((attention + active + recent).map(\.id))
        history = runs.boardHistory().filter { !visible.contains($0.id) }
    }
}
