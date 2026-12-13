import Foundation
import SwiftUI

struct FailedJob: Decodable, Identifiable, Sendable {
    struct Step: Decodable, Identifiable, Sendable {
        let name: String
        let number: Int
        let conclusion: String?

        var id: Int { number }
    }

    let id: Int
    let name: String
    let htmlUrl: URL?
    let conclusion: String?
    let steps: [Step]?

    var failedSteps: [Step] {
        (steps ?? []).filter { Self.isFailure($0.conclusion) }
    }

    func url(for step: Step, fallback: URL) -> URL {
        guard let htmlUrl, var components = URLComponents(url: htmlUrl, resolvingAgainstBaseURL: false) else {
            return fallback
        }
        components.fragment = "step:\(step.number):1"
        return components.url ?? htmlUrl
    }

    fileprivate static func isFailure(_ conclusion: String?) -> Bool {
        conclusion == "failure" || conclusion == "timed_out" || conclusion == "startup_failure"
    }
}

struct JobsPage: Decodable {
    let totalCount: Int
    let jobs: [FailedJob]

    var failedJobs: [FailedJob] { jobs.filter { FailedJob.isFailure($0.conclusion) || !$0.failedSteps.isEmpty } }
}

extension GitHubClient {
    func failedJobs(for run: WorkflowRun, repo: String) async throws -> [FailedJob] {
        let attempt = run.runAttempt.map { "/attempts/\($0)" } ?? ""
        let path = "/repos/\(repo)/actions/runs/\(run.id)\(attempt)/jobs"
        var failed: [FailedJob] = []
        var pageNumber = 1
        let pageSize = 100

        while true {
            let (data, response) = try await send(request("\(path)?per_page=\(pageSize)&page=\(pageNumber)"))
            try check(response)
            let page = try Self.decoder().decode(JobsPage.self, from: data)
            failed.append(contentsOf: page.failedJobs)
            if page.jobs.isEmpty || pageNumber * pageSize >= page.totalCount { return failed }
            pageNumber += 1
        }
    }
}

struct FailedJobsView: View {
    let run: WorkflowRun
    let repo: String
    let store: RunStore
    @State private var jobs: [FailedJob]?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Button("Try again") { retry += 1 }
                    .buttonStyle(.link)
            } else if let jobs {
                if jobs.isEmpty {
                    Text("No failed jobs reported.").foregroundStyle(.secondary)
                }
                ForEach(jobs) { job in
                    Link(destination: job.htmlUrl ?? run.htmlUrl) {
                        Label(job.name, systemImage: "arrow.up.right.square")
                    }
                    ForEach(job.failedSteps) { step in
                        Link(destination: job.url(for: step, fallback: run.htmlUrl)) {
                            Label(step.name, systemImage: "arrow.turn.down.right")
                        }
                        .padding(.leading, 14)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading failed jobs…").foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .padding(.leading, 32)
        .padding(.bottom, 6)
        .task(id: retry) {
            error = nil
            do {
                jobs = try await store.failedJobs(for: run, repo: repo)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
