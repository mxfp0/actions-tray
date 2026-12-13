import Foundation
import Testing
@testable import ActionsTray

struct JobTests {
    @Test
    func decodesFailedJobsAndStepsWithDirectLinks() throws {
        let payload = """
        {"total_count": 4, "jobs": [
          {"id": 1, "name": "build", "conclusion": "success"},
          {"id": 2, "name": "test", "conclusion": "failure",
           "html_url": "https://github.com/owner/repo/actions/runs/10/job/2",
           "steps": [
             {"name": "Set up job", "number": 1, "conclusion": "success"},
             {"name": "Run tests", "number": 2, "conclusion": "failure"},
             {"name": "Publish", "number": 3, "conclusion": "skipped"}
           ]},
          {"id": 3, "name": "deploy", "conclusion": "timed_out", "steps": null},
          {"id": 4, "name": "lint", "conclusion": "success",
           "steps": [{"name": "Lint", "number": 1, "conclusion": "failure"}]}
        ]}
        """
        let page = try GitHubClient.decoder().decode(JobsPage.self, from: Data(payload.utf8))
        let fallback = try #require(URL(string: "https://github.com/owner/repo/actions/runs/10"))

        #expect(page.totalCount == 4)
        #expect(page.failedJobs.map(\.id) == [2, 3, 4])
        let job = try #require(page.failedJobs.first)
        let step = try #require(job.failedSteps.first)
        #expect(job.failedSteps.map(\.name) == ["Run tests"])
        #expect(job.url(for: step, fallback: fallback).absoluteString == "https://github.com/owner/repo/actions/runs/10/job/2#step:2:1")
        #expect(page.failedJobs[1].failedSteps.isEmpty)
        #expect(page.failedJobs[2].url(for: step, fallback: fallback) == fallback)
    }
}
