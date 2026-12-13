import Foundation

struct RunFilter: Codable, Equatable, Sendable {
    var branch: String?
    var workflowID: Int?
    var author: String?
    var myWork = false

    var isEmpty: Bool { branch == nil && workflowID == nil && author == nil && !myWork }

    func matches(_ run: WorkflowRun, login: String?, myPullRequests: Set<Int>) -> Bool {
        if let branch, run.headBranch != branch { return false }
        if let workflowID, run.workflowId != workflowID { return false }
        if let author, !isSameLogin(run.actor?.login, author) { return false }
        return !myWork || isSameLogin(run.actor?.login, login) || run.pullRequests.contains { myPullRequests.contains($0.id) }
    }

    private func isSameLogin(_ actor: String?, _ login: String?) -> Bool {
        guard let actor, let login else { return false }
        return actor.caseInsensitiveCompare(login) == .orderedSame
    }
}
