import Foundation

enum NotifyMode: String, CaseIterable, Identifiable {
    case all, failuresAndRecoveries, failures, off

    var id: Self { self }

    var label: String {
        switch self {
        case .all: "All finished runs"
        case .failuresAndRecoveries: "Failures and recoveries"
        case .failures: "Failures only"
        case .off: "Off"
        }
    }

    func includes(_ alert: RunAlert) -> Bool {
        switch self {
        case .all: true
        case .failuresAndRecoveries: alert.run.state == .failure || alert.recovered
        case .failures: alert.run.state == .failure
        case .off: false
        }
    }
}

struct RunAlert {
    let run: WorkflowRun
    let recovered: Bool
}

struct NotificationTracker {
    private struct RunOrder: Comparable {
        let createdAt: Date
        let id: Int
        var attempt = 1

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.createdAt, lhs.id, lhs.attempt) < (rhs.createdAt, rhs.id, rhs.attempt)
        }
    }

    private struct Observation {
        let attempt: Int
        let pending: Bool
        let updatedAt: Date
        let poll: Int
    }

    private struct Outcome {
        let order: RunOrder
        let failed: Bool
    }

    private static let historyLimit = 200
    private var poll = 0
    private var newestRun: RunOrder?
    private var observations: [Int: Observation] = [:]
    private var outcomes: [WorkflowRun.BranchKey: Outcome] = [:]

    mutating func update(_ runs: [WorkflowRun], mode: NotifyMode) -> [RunAlert] {
        let previousNewest = newestRun
        let initialPoll = poll == 0
        poll += 1
        var alerts: [RunAlert] = []
        let closedRunIDs = Set(runs.lazy.filter(\.belongsToClosedPullRequest).map(\.id))
        if !closedRunIDs.isEmpty {
            outcomes = outcomes.filter { !closedRunIDs.contains($0.value.order.id) }
        }

        let orderedRuns = runs.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        for run in orderedRuns {
            let runOrder = RunOrder(createdAt: run.createdAt, id: run.id)
            newestRun = max(newestRun ?? runOrder, runOrder)
            let previous = observations[run.id]
            var order = runOrder
            order.attempt = run.runAttempt ?? previous?.attempt ?? 1
            if let previous {
                if order.attempt < previous.attempt ||
                    (order.attempt == previous.attempt && run.updatedAt < previous.updatedAt) {
                    continue
                }
                if order.attempt == previous.attempt && run.isPending && !previous.pending {
                    // Older payloads can indicate a rerun through a fresh pending status.
                    guard run.runAttempt == nil, run.updatedAt > previous.updatedAt else { continue }
                    order.attempt += 1
                }
            }
            observations[run.id] = Observation(
                attempt: order.attempt, pending: run.isPending, updatedAt: run.updatedAt, poll: poll
            )
            guard !run.isPending, !closedRunIDs.contains(run.id) else { continue }

            let recovered = recordOutcome(of: run, at: order)
            let isNewCompletion: Bool
            if let previous {
                isNewCompletion = previous.pending || order.attempt > previous.attempt
            } else {
                isNewCompletion = previousNewest.map { runOrder > $0 } ?? true
            }
            let alert = RunAlert(run: run, recovered: recovered)
            if !initialPoll && isNewCompletion && mode.includes(alert) {
                alerts.append(alert)
            }
        }

        trimHistory()
        return alerts.reversed()
    }

    private mutating func recordOutcome(of run: WorkflowRun, at order: RunOrder) -> Bool {
        guard run.state == .failure || run.state == .success else { return false }
        let previous = outcomes[run.branchKey]
        if let previous, order <= previous.order { return false }
        outcomes[run.branchKey] = Outcome(order: order, failed: run.state == .failure)
        return previous?.failed == true && run.state == .success
    }

    private mutating func trimHistory() {
        if observations.count > Self.historyLimit {
            let oldest = observations.filter { !$0.value.pending || $0.value.poll != poll }.sorted { lhs, rhs in
                (lhs.value.poll, lhs.value.updatedAt, lhs.key) < (rhs.value.poll, rhs.value.updatedAt, rhs.key)
            }
            for entry in oldest.prefix(max(0, oldest.count - Self.historyLimit)) {
                observations[entry.key] = nil
            }
        }
        if outcomes.count > Self.historyLimit {
            let oldest = outcomes.sorted { $0.value.order < $1.value.order }
            for entry in oldest.prefix(outcomes.count - Self.historyLimit) {
                outcomes[entry.key] = nil
            }
        }
    }
}
