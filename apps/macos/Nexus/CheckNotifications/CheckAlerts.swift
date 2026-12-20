import Foundation

/// CI that failed on a commit of a pull request.
nonisolated struct FailedChecks: Equatable, Sendable {
    let pullRequest: PullRequest
    let commit: String
    /// The names of the checks, at least one.
    let names: [String]
}

nonisolated enum CheckAlerts {
    static let maxIndividual = 3
    static let summaryURL = URL(string: "https://github.com/pulls")!

    static func alerts(for failures: [FailedChecks]) -> [Alert] {
        failures.count > maxIndividual ? [summary(of: failures)] : failures.map(alert)
    }

    static func alert(for failure: FailedChecks) -> Alert {
        let pullRequest = failure.pullRequest
        let title = "CI failed on \(pullRequest.title)"
        var names: [String] = []
        // Two workflows can have a check with the same name.
        for name in failure.names where !names.contains(name) { names.append(name) }
        return Alert(
            id: "ci-\(pullRequest.id)-\(failure.commit)",
            title: title,
            subtitle: "\(pullRequest.repository) #\(pullRequest.number)",
            body: "\(CommentAlerts.list(names)) failed.",
            spokenText: "\(title) in \(pullRequest.repositoryName)",
            url: pullRequest.url.appending(path: "checks"),
            // With the comments on the same pull request.
            group: "\(pullRequest.repository)#\(pullRequest.number)"
        )
    }

    static func summary(of failures: [FailedChecks]) -> Alert {
        let title = "CI failed on \(failures.count) PRs"
        return Alert(
            id: "ci-summary-" + failures.map { "\($0.pullRequest.id)-\($0.commit)" }.joined(separator: ","),
            title: title,
            body: "\(CommentAlerts.list(failures.map { "\($0.pullRequest.repositoryName) #\($0.pullRequest.number)" })).",
            spokenText: title,
            url: summaryURL
        )
    }
}
