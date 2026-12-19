import Foundation

/// How CI is doing on the latest commit of a pull request.
nonisolated struct PullRequestChecks: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case passing
        /// At least one check failed. Others may still be running.
        case failing
        /// Running, without checks, or stopped without a failure, such as by a cancelled run.
        case other
    }

    let pullRequest: PullRequest
    let commit: String
    let state: State
}

nonisolated protocol PullRequestChecksLoading: Sendable {
    /// Of the open pull requests that the user opened or is assigned to.
    func checks() async throws -> [PullRequestChecks]
}

nonisolated struct GitHubPullRequestChecks: PullRequestChecksLoading {
    /// The ones updated last. It's one page of GitHub's search.
    static let maxPullRequests = 100
    /// GitHub gives a query 10 seconds, and looking up checks is slow.
    static let batchSize = 25
    static let minBatchSize = 5
    static let query = "is:pr is:open (author:@me OR assignee:@me) sort:updated-desc"

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()

    func checks() async throws -> [PullRequestChecks] {
        let token = try await tokenProvider.token()
        let search: GraphQLResult<SearchResponse> = try await client.graphQL(
            GitHubPullRequestSearch.graphQL,
            variables: SearchVariables(query: Self.query, first: Self.maxPullRequests, after: nil),
            token: token
        )
        let pullRequests = search.data.pullRequests
        var checks: [PullRequestChecks] = []
        for start in stride(from: 0, to: pullRequests.count, by: Self.batchSize) {
            checks += try await self.checks(of: Array(pullRequests[start...].prefix(Self.batchSize)), token: token)
        }
        return checks
    }

    private func checks(of pullRequests: [PullRequest], token: String) async throws -> [PullRequestChecks] {
        do {
            let result: GraphQLResult<Response> = try await client.graphQL(
                Self.graphQL, variables: StatusVariables(ids: pullRequests.map(\.id)), token: token
            )
            let commits = Dictionary(
                result.data.nodes.compactMap { node in node?.id.flatMap { id in node?.commit.map { (id, $0) } } },
                uniquingKeysWith: { $1 }
            )
            return pullRequests.compactMap { pullRequest in
                commits[pullRequest.id].map { PullRequestChecks(pullRequest: pullRequest, commit: $0.oid, state: $0.state) }
            }
        } catch GitHubError.unavailable where pullRequests.count > Self.minBatchSize {
            // Ask for each half on its own.
            let half = pullRequests.count / 2
            return try await checks(of: Array(pullRequests[..<half]), token: token)
                + checks(of: Array(pullRequests[half...]), token: token)
        }
    }

    /// Counts the checks by state, since the rollup's own state also says
    /// FAILURE for a cancelled run.
    static let graphQL = """
        query PullRequestChecks($ids: [ID!]!) {
          nodes(ids: $ids) {
            ... on PullRequest {
              id
              commits(last: 1) { nodes { commit { oid statusCheckRollup { state contexts(first: 1) {
                checkRunCountsByState { state count }
                statusContextCountsByState { state count }
              } } } } }
            }
          }
        }
        """

    private struct Response: Decodable, Sendable {
        /// Null for an ID GitHub can't find.
        let nodes: [Node?]

        struct Node: Decodable, Sendable {
            let id: String?
            let commits: Commits?

            var commit: Commit? { commits?.nodes.last?.commit }
        }
        struct Commits: Decodable, Sendable { let nodes: [CommitNode] }
        struct CommitNode: Decodable, Sendable { let commit: Commit }
        struct Commit: Decodable, Sendable {
            let oid: String
            let statusCheckRollup: Rollup?

            var state: PullRequestChecks.State {
                guard let statusCheckRollup else { return .other }
                let counts = (statusCheckRollup.contexts.checkRunCountsByState ?? [])
                    + (statusCheckRollup.contexts.statusContextCountsByState ?? [])
                if counts.contains(where: { $0.count > 0 && PullRequestActivity.FailedCheck.states.contains($0.state) }) { return .failing }
                return statusCheckRollup.state == "SUCCESS" ? .passing : .other
            }
        }
        struct Rollup: Decodable, Sendable {
            let state: String
            let contexts: Contexts
        }
        struct Contexts: Decodable, Sendable {
            let checkRunCountsByState: [Count]?
            let statusContextCountsByState: [Count]?
        }
        struct Count: Decodable, Sendable {
            let state: String
            let count: Int
        }
    }
}
