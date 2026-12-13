import Foundation
import Observation

enum AddRepositoryError: LocalizedError {
    case invalid, duplicate, noToken

    var errorDescription: String? {
        switch self {
        case .invalid: "Use owner/repo or a GitHub URL."
        case .duplicate: "Already watching that repository."
        case .noToken: "No GitHub token available."
        }
    }
}

@MainActor
@Observable
final class RunStore {
    private let defaults: UserDefaults
    private(set) var repos: [String] {
        didSet { defaults.set(repos, forKey: Keys.repos) }
    }
    var pollInterval: Int {
        didSet {
            defaults.set(pollInterval, forKey: Keys.pollInterval)
            start()
        }
    }
    var notifyMode: NotifyMode {
        didSet { defaults.set(notifyMode.rawValue, forKey: Keys.notifyMode) }
    }
    private var filters: [String: RunFilter] {
        didSet { defaults.set(try? JSONEncoder().encode(filters), forKey: Keys.filters) }
    }
    private(set) var states: [String: RepoState] = [:]
    private(set) var isRefreshing = false
    private(set) var authError: String?
    private(set) var tokenSource: TokenSource?
    private(set) var rateLimitUntil: Date?
    private var lastWake: Date?

    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored private var client: GitHubClient?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var trackers: [String: NotificationTracker] = [:]
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var refreshAgain = false

    private enum Keys {
        static let repos = "repos"
        static let filters = "filters"
        static let pollInterval = "pollInterval"
        static let notifyMode = "notifyMode"
    }

    init(defaults: UserDefaults = .standard, client: GitHubClient? = nil) {
        self.defaults = defaults
        self.client = client
        repos = defaults.stringArray(forKey: Keys.repos) ?? []
        pollInterval = defaults.object(forKey: Keys.pollInterval) as? Int ?? 30
        notifyMode = defaults.string(forKey: Keys.notifyMode).flatMap(NotifyMode.init) ?? .all
        filters = defaults.data(forKey: Keys.filters).flatMap {
            try? JSONDecoder().decode([String: RunFilter].self, from: $0)
        } ?? [:]
    }

    func filter(for repo: String) -> RunFilter { filters[repo] ?? RunFilter() }

    func setFilter(_ filter: RunFilter, for repo: String) {
        guard repos.contains(repo), filter != self.filter(for: repo) else { return }
        filters[repo] = filter.isEmpty ? nil : filter
        trackers[repo] = nil
        states[repo]?.retryAt = nil
        revision += 1
        start()
    }

    func filteredRuns(for repo: String) -> [WorkflowRun] {
        states[repo]?.filtered(by: filter(for: repo)) ?? []
    }

    var lastRefresh: Date? {
        let timestamps = repos.compactMap { states[$0]?.lastSuccess }
        return timestamps.count == repos.count ? timestamps.min() : nil
    }

    var isStale: Bool {
        guard !repos.isEmpty else { return false }
        if authError != nil || rateLimitUntil != nil || repos.contains(where: { states[$0]?.error != nil }) {
            return true
        }
        guard let lastRefresh else { return false }
        return lastRefresh < (lastWake ?? .distantPast)
    }

    var activeCount: Int {
        repos.reduce(0) { $0 + filteredRuns(for: $1).count { $0.state.isActive } }
    }

    var overall: RunState? {
        guard !isStale, lastRefresh != nil else { return nil }
        let board = repos.flatMap { filteredRuns(for: $0).boardRuns() }
        guard !board.isEmpty else { return nil }
        if board.contains(where: \.state.isActive) { return .running }
        if board.contains(where: { $0.state == .failure }) { return .failure }
        if board.contains(where: { $0.state == .actionRequired }) { return .actionRequired }
        return .success
    }

    func wake() {
        lastWake = .now
        start()
    }

    func start() {
        if isRefreshing {
            refreshAgain = true
        } else {
            schedule(after: 0, trigger: .restart)
        }
    }

    private func schedule(after delay: TimeInterval, trigger: RefreshTrigger = .timer) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.refresh(trigger)
        }
    }

    private func dueDate(for repo: String) -> Date {
        if let retry = states[repo]?.retryAt { return retry }
        guard let last = states[repo]?.lastSuccess else { return .distantPast }
        let active = filteredRuns(for: repo).contains { $0.state.isActive }
        return last.addingTimeInterval(active ? 5 : TimeInterval(max(5, pollInterval)))
    }

    func nextDelay(now: Date = .now) -> TimeInterval {
        if let rateLimitUntil, rateLimitUntil > now {
            return rateLimitUntil.timeIntervalSince(now)
        }
        if authError != nil { return max(60, TimeInterval(pollInterval)) }
        guard let next = repos.map({ dueDate(for: $0) }).min() else { return TimeInterval(max(5, pollInterval)) }
        return max(0, next.timeIntervalSince(now))
    }

    enum RefreshTrigger { case manual, restart, timer }

    func refresh(_ trigger: RefreshTrigger = .manual) async {
        guard !isRefreshing else { return }
        if trigger == .manual {
            pollTask?.cancel()
            for repo in repos where states[repo]?.actionError != nil { states[repo]?.actionError = nil }
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            if pollTask != nil { schedule(after: nextDelay()) }
        }
        var reason = trigger
        repeat {
            refreshAgain = false
            if let rateLimitUntil, rateLimitUntil > .now { return }
            rateLimitUntil = nil
            let targets = repos.filter { repo in
                switch reason {
                case .manual: true
                case .restart: (states[repo]?.retryAt ?? .distantPast) <= .now
                case .timer: dueDate(for: repo) <= .now
                }
            }
            if !targets.isEmpty, let client = await authorizedClient() {
                await fetch(targets, client: client)
            }
            reason = .restart
        } while refreshAgain && !Task.isCancelled
    }

    func addRepository(_ input: String) async throws {
        guard let slug = Self.slug(from: input) else { throw AddRepositoryError.invalid }
        let fullName = try await withClient { try await $0.repositoryFullName(slug) }
        guard !repos.contains(where: { $0.caseInsensitiveCompare(fullName) == .orderedSame }) else {
            throw AddRepositoryError.duplicate
        }
        repos.append(fullName)
        start()
    }

    func removeRepository(_ repo: String) {
        repos.removeAll { $0 == repo }
        states[repo] = nil
        filters[repo] = nil
        trackers[repo] = nil
    }

    func moveRepository(_ repo: String, by offset: Int) {
        guard let index = repos.firstIndex(of: repo), repos.indices.contains(index + offset) else { return }
        repos.swapAt(index, index + offset)
    }

    func setToken(_ token: String?) {
        TokenProvider.save(token?.trimmingCharacters(in: .whitespacesAndNewlines))
        revision += 1
        client = nil
        tokenSource = nil
        states = [:]
        trackers = [:]
        rateLimitUntil = nil
        start()
    }

    func failedJobs(for run: WorkflowRun, repo: String) async throws -> [FailedJob] {
        try await withClient { try await $0.failedJobs(for: run, repo: repo) }
    }

    func rerunFailedJobs(_ run: WorkflowRun, repo: String) async {
        await perform(on: repo) { try await $0.rerunFailedJobs(repo: repo, runID: run.id) }
    }

    func cancel(_ run: WorkflowRun, repo: String) async {
        await perform(on: repo) { try await $0.cancel(repo: repo, runID: run.id) }
    }

    private func perform(on repo: String, _ action: (GitHubClient) async throws -> Void) async {
        do {
            try await withClient(action)
            states[repo]?.actionError = nil
            start()
        } catch {
            states[repo]?.actionError = error.localizedDescription
        }
    }

    private func fetch(_ targets: [String], client: GitHubClient) async {
        let version = revision
        await withTaskGroup(of: (String, Result<RepoState, Error>).self) { group in
            for repo in targets {
                let previous = states[repo] ?? RepoState()
                let myWork = filter(for: repo).myWork
                group.addTask {
                    var next = previous
                    do {
                        try await next.refresh(client: client, repo: repo, myWork: myWork)
                        return (repo, .success(next))
                    } catch {
                        return (repo, .failure(error))
                    }
                }
            }

            for await (repo, result) in group {
                guard !Task.isCancelled, revision == version, repos.contains(repo) else { continue }
                switch result {
                case .success(var next):
                    next.actionError = states[repo]?.actionError
                    states[repo] = next
                    let runs = filteredRuns(for: repo)
                    for alert in trackers[repo, default: NotificationTracker()].update(runs, mode: notifyMode) {
                        notifier.runFinished(alert.run, repo: repo, recovered: alert.recovered)
                    }
                case .failure(let error):
                    states[repo, default: RepoState()].recordFailure(error)
                    handleAPIError(error)
                }
            }
        }
    }

    private func handleAPIError(_ error: Error) {
        switch error {
        case GitHubClient.APIError.unauthorized:
            client = nil
            authError = error.localizedDescription
        case GitHubClient.APIError.rateLimited(let reset):
            let retry = reset ?? Date.now.addingTimeInterval(60)
            rateLimitUntil = max(rateLimitUntil ?? .distantPast, retry)
        default: break
        }
    }

    private func withClient<T>(_ action: (GitHubClient) async throws -> T) async throws -> T {
        if let rateLimitUntil, rateLimitUntil > .now {
            throw GitHubClient.APIError.rateLimited(reset: rateLimitUntil)
        }
        guard let client = await authorizedClient() else { throw AddRepositoryError.noToken }
        do {
            return try await action(client)
        } catch {
            handleAPIError(error)
            throw error
        }
    }

    private func authorizedClient() async -> GitHubClient? {
        if let client { return client }
        let version = revision
        let resolved = await Task.detached { TokenProvider.resolve() }.value
        guard version == revision else { return nil }
        guard let resolved else {
            authError = "No GitHub token. Run `gh auth login`, or add a token in Settings."
            return nil
        }
        authError = nil
        tokenSource = resolved.source
        let client = GitHubClient(token: resolved.token)
        self.client = client
        return client
    }

    static func slug(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www.", "github.com/"] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        let parts = text.split(separator: "/").prefix(2).map(String.init)
        guard parts.count == 2 else { return nil }
        let owner = parts[0]
        let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard [owner, name].allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }) else {
            return nil
        }
        return "\(owner)/\(name)"
    }
}
