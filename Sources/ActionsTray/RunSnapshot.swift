import Foundation

struct RunSnapshot: Sendable {
    var recent: [WorkflowRun] = []
    var etag: String?
    var hasMore = false
    var lastScan: Date?
    var older: [WorkflowRun] = []
    var pendingPages: [String: PendingPage] = [:]

    struct PendingPage: Sendable {
        let etag: String?
        let runs: [WorkflowRun]
    }

    var runs: [WorkflowRun] { recent + older }
}

extension GitHubClient {
    func snapshot(repo: String, previous: RunSnapshot, now: Date = .now) async throws -> RunSnapshot {
        let path = "/repos/\(repo)/actions/runs"
        var query = request("\(path)?per_page=100")
        query.setValue(previous.etag, forHTTPHeaderField: "If-None-Match")
        let (data, response) = try await send(query)
        var snapshot = previous
        if response.statusCode != 304 {
            try check(response)
            snapshot.recent = try Self.decoder().decode(RunsPage.self, from: data).workflowRuns
            snapshot.etag = response.value(forHTTPHeaderField: "ETag")
            snapshot.hasMore = response.hasNextPage
        }

        let scan = snapshot.hasMore && now.timeIntervalSince(snapshot.lastScan ?? .distantPast) >= 120
        if response.statusCode == 304, !scan, !previous.older.contains(where: \.isPending) {
            return previous
        }
        var known = Set(snapshot.recent.map(\.id))
        let displaced = previous.runs.filter { $0.isPending && !known.contains($0.id) }
        let statuses = Set(displaced.compactMap(\.status))
        snapshot.older = []

        // Discover old reruns periodically. Between scans, revalidate only occupied queues.
        for status in ["requested", "pending", "queued", "waiting", "in_progress", "action_required"]
            where scan || statuses.contains(status) {
            let page = try await pendingPage("\(path)?status=\(status)", cached: previous.pendingPages[status])
            snapshot.pendingPages[status] = page
            snapshot.older += page.runs.filter { known.insert($0.id).inserted }
        }
        if scan { snapshot.lastScan = now }

        // A run leaving a queue can have finished or changed status between requests.
        for run in displaced where !known.contains(run.id) {
            if let latest = try await lookup(path, id: run.id) {
                snapshot.older.append(latest)
            }
        }

        // Unrelated first-page traffic must not erase a known branch failure.
        if snapshot.hasMore {
            let completed = Set(snapshot.runs.boardRuns().filter { !$0.isPending }.map(\.branchKey))
            for run in previous.runs.boardRuns() where run.state == .failure
                && !known.contains(run.id) && !completed.contains(run.branchKey) {
                if !scan {
                    snapshot.older.append(run)
                } else if let latest = try await lookup(path, id: run.id) {
                    snapshot.older.append(latest)
                }
            }
        }
        return snapshot
    }

    private func lookup(_ path: String, id: Int) async throws -> WorkflowRun? {
        do {
            return try await get("\(path)/\(id)", as: WorkflowRun.self)
        } catch APIError.notFound {
            return nil
        }
    }

    private func pendingPage(_ path: String, cached: RunSnapshot.PendingPage?) async throws -> RunSnapshot.PendingPage {
        var query = request("\(path)&per_page=100&page=1")
        query.setValue(cached?.etag, forHTTPHeaderField: "If-None-Match")
        let (data, response) = try await send(query)
        if response.statusCode == 304, let cached { return cached }
        try check(response)
        let decode = { (data: Data) in try Self.decoder().decode(RunsPage.self, from: data).workflowRuns }
        var runs = try decode(data)
        if response.hasNextPage {
            runs += try await pages(path, from: 2, decode: decode)
        }
        let etag = response.hasNextPage ? nil : response.value(forHTTPHeaderField: "ETag")
        return .init(etag: etag, runs: runs.filter(\.isPending))
    }

    func myPullRequests(repo: String, login: String) async throws -> Set<Int> {
        struct PullRequest: Decodable {
            let id: Int
            let user: WorkflowRun.Actor?
        }
        let pulls = try await pages("/repos/\(repo)/pulls?state=open") { data in
            try Self.decoder().decode([PullRequest].self, from: data)
        }
        return Set(pulls.filter { $0.user?.login.caseInsensitiveCompare(login) == .orderedSame }.map(\.id))
    }

    private func pages<T>(_ path: String, from first: Int = 1, decode: (Data) throws -> [T]) async throws -> [T] {
        var results: [T] = []
        var page = first
        while true {
            let (data, response) = try await send(request("\(path)&per_page=100&page=\(page)"))
            try check(response)
            results += try decode(data)
            if !response.hasNextPage { return results }
            page += 1
        }
    }
}

private extension HTTPURLResponse {
    var hasNextPage: Bool { value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true }
}
