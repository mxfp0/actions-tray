import Foundation
import Testing
@testable import ActionsTray

struct NotificationTests {
    @Test
    func seedsFailureAndAlertsOnlyFirstRecovery() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure")
        let recovered = try run(2)
        let passed = try run(3)

        #expect(tracker.update([failed], mode: .failuresAndRecoveries).isEmpty)
        let alerts = tracker.update([passed, recovered, failed], mode: .failuresAndRecoveries)
        #expect(alerts.map(\.run.id) == [2])
        #expect(alerts.first?.recovered == true)
        #expect(tracker.update([passed, recovered, failed], mode: .failuresAndRecoveries).isEmpty)
    }

    @Test
    func allCompletionsIdentifiesRecoveries() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure")
        let recovered = try run(2)
        let passed = try run(3)
        let cancelled = try run(4, conclusion: "cancelled")

        #expect(tracker.update([], mode: .all).isEmpty)
        let alerts = tracker.update([cancelled, passed, recovered, failed], mode: .all)
        #expect(alerts.map(\.run.id) == [4, 3, 2, 1])
        #expect(alerts.map(\.recovered) == [false, false, true, false])
    }

    @Test(arguments: [NotifyMode.failures, .off])
    func existingModesSuppressRecovery(mode: NotifyMode) throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure")
        let recovered = try run(2)

        #expect(tracker.update([], mode: mode).isEmpty)
        let alerts = tracker.update([recovered, failed], mode: mode)
        #expect(alerts.map(\.run.id) == (mode == .failures ? [1] : []))
        #expect(tracker.update([recovered, failed], mode: .all).isEmpty)
    }

    @Test
    func recoveryIsScopedToWorkflowBranchAndHeadRepository() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure")
        let otherWorkflow = try run(2, workflow: 2)
        let otherBranch = try run(3, branch: "other")
        let otherFork = try run(4, headRepository: "fork/repo")
        let recovered = try run(5)

        #expect(tracker.update([failed], mode: .all).isEmpty)
        #expect(tracker.update([otherFork, otherBranch, otherWorkflow, failed], mode: .failuresAndRecoveries).isEmpty)
        let alerts = tracker.update([recovered, otherFork, otherBranch, otherWorkflow, failed], mode: .all)
        #expect(alerts.map(\.run.id) == [5])
        #expect(alerts.first?.recovered == true)
    }

    @Test
    func rerunCanFinishBetweenPolls() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, attempt: 1, conclusion: "failure")
        let failedRerun = try run(1, attempt: 2, conclusion: "failure")
        let recovered = try run(1, attempt: 3)

        #expect(tracker.update([failed], mode: .failuresAndRecoveries).isEmpty)
        let failure = tracker.update([failedRerun], mode: .failuresAndRecoveries)
        #expect(failure.map(\.run.runAttempt) == [2])
        #expect(failure.first?.recovered == false)
        let recovery = tracker.update([recovered], mode: .failuresAndRecoveries)
        #expect(recovery.map(\.run.runAttempt) == [3])
        #expect(recovery.first?.recovered == true)
        #expect(tracker.update([failedRerun], mode: .all).isEmpty)
        #expect(tracker.update([recovered], mode: .all).isEmpty)
    }

    @Test
    func waitsForApprovalAndDetectsCompletionWithoutAttemptNumber() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure")
        let waiting = try run(1, status: "waiting", conclusion: nil, updatedAt: 2)
        let recovered = try run(1, updatedAt: 3)

        #expect(tracker.update([failed], mode: .all).isEmpty)
        #expect(tracker.update([waiting], mode: .all).isEmpty)
        let alerts = tracker.update([recovered], mode: .failuresAndRecoveries)
        #expect(alerts.map(\.run.id) == [1])
        #expect(alerts.first?.recovered == true)
    }

    @Test
    func lateCompletionCannotChangeNewerBranchOutcome() throws {
        var tracker = NotificationTracker()
        let olderPending = try run(1, status: "in_progress", conclusion: nil)
        let olderFailed = try run(1, conclusion: "failure", updatedAt: 3)
        let newerPassed = try run(2)
        let latestPassed = try run(3)

        #expect(tracker.update([newerPassed, olderPending], mode: .all).isEmpty)
        let failure = tracker.update([newerPassed, olderFailed], mode: .failuresAndRecoveries)
        #expect(failure.map(\.run.id) == [1])
        #expect(tracker.update([latestPassed, newerPassed, olderFailed], mode: .failuresAndRecoveries).isEmpty)
    }

    @Test
    func olderSuccessCannotRecoverNewerFailure() throws {
        var tracker = NotificationTracker()
        let olderPending = try run(1, status: "in_progress", conclusion: nil)
        let olderPassed = try run(1, updatedAt: 3)
        let failed = try run(2, conclusion: "failure")
        let recovered = try run(3)

        #expect(tracker.update([failed, olderPending], mode: .all).isEmpty)
        #expect(tracker.update([failed, olderPassed], mode: .failuresAndRecoveries).isEmpty)
        let alerts = tracker.update([recovered, failed, olderPassed], mode: .failuresAndRecoveries)
        #expect(alerts.map(\.run.id) == [3])
        #expect(alerts.first?.recovered == true)
    }

    @Test
    func ignoresClosedPullRequestsAndDeduplicatesAcrossMissingPolls() throws {
        var tracker = NotificationTracker()
        let closedFailure = try run(1, conclusion: "failure", closedPullRequest: true)
        let passing = try run(2)
        let closedSuccess = try run(3, closedPullRequest: true)

        #expect(tracker.update([closedFailure], mode: .all).isEmpty)
        let alerts = tracker.update([closedSuccess, passing, closedFailure], mode: .all)
        #expect(alerts.map(\.run.id) == [2])
        #expect(alerts.first?.recovered == false)
        #expect(tracker.update([], mode: .all).isEmpty)
        #expect(tracker.update([passing], mode: .all).isEmpty)
    }

    @Test
    func closingPullRequestRemovesRememberedFailure() throws {
        var tracker = NotificationTracker()
        let failed = try run(1, conclusion: "failure", closedPullRequest: false)
        let closed = try run(1, conclusion: "failure", closedPullRequest: true)
        let passing = try run(2)

        #expect(tracker.update([failed], mode: .all).isEmpty)
        let alerts = tracker.update([closed, passing], mode: .all)
        #expect(alerts.map(\.run.id) == [2])
        #expect(alerts.first?.recovered == false)
    }

    @Test
    func pendingRunsSurviveHistoryTrimming() throws {
        var tracker = NotificationTracker()
        let runs = try (1...205).map { try run($0, status: "queued", conclusion: nil) }
        #expect(tracker.update(runs, mode: .all).isEmpty)
        let completed = try run(1, updatedAt: 300)
        #expect(tracker.update([completed], mode: .all).map(\.run.id) == [1])
    }

    private func run(
        _ id: Int,
        workflow: Int = 1,
        branch: String = "main",
        headRepository: String = "owner/repo",
        attempt: Int? = nil,
        status: String = "completed",
        conclusion: String? = "success",
        updatedAt: Int? = nil,
        closedPullRequest: Bool? = nil
    ) throws -> WorkflowRun {
        var data: [String: Any] = [
            "id": id,
            "name": "CI",
            "display_title": "Check changes",
            "head_branch": branch,
            "event": closedPullRequest == nil ? "push" : "pull_request",
            "status": status,
            "html_url": "https://github.com/owner/repo/actions/runs/\(id)",
            "run_number": id,
            "workflow_id": workflow,
            "created_at": id,
            "updated_at": updatedAt ?? id,
            "pull_requests": closedPullRequest == false ? [["id": 1]] : [],
            "repository": ["full_name": "owner/repo"],
            "head_repository": ["full_name": headRepository]
        ]
        data["run_attempt"] = attempt
        data["conclusion"] = conclusion
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(WorkflowRun.self, from: JSONSerialization.data(withJSONObject: data))
    }
}
