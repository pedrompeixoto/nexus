import Foundation

/// How CI is doing on the latest commit of a pull request.
nonisolated struct PullRequestChecks: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Everything is finished, and nothing failed.
        case passing
        /// How many checks failed. Others may still be running.
        case failing(Int)
        /// Running, or nothing ran to the end.
        case other
    }

    let pullRequest: PullRequest
    let commit: String
    let state: State
}

nonisolated struct PullRequestChecksResult: Equatable, Sendable {
    var checks: [PullRequestChecks] = []
    /// Why some pull requests are missing, such as an organization that
    /// enforces SAML.
    var problem: GitHubError?
}

nonisolated protocol PullRequestChecksLoading: Sendable {
    /// Of the open pull requests that the user opened or is assigned to.
    func checks() async throws -> PullRequestChecksResult
}

nonisolated struct GitHubPullRequestChecks: PullRequestChecksLoading {
    /// The ones updated last.
    static let maxPullRequests = 100
    /// GitHub gives a query 10 seconds, and looking up checks is slow.
    static let batchSize = 25
    static let minBatchSize = 5
    static let query = "is:pr is:open (author:@me OR assignee:@me) sort:updated-desc"

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()

    func checks() async throws -> PullRequestChecksResult {
        let token = try await tokenProvider.token()
        var (pullRequests, problem) = try await search(token: token)
        var result = PullRequestChecksResult()
        while !pullRequests.isEmpty {
            let batch = try await checks(of: Array(pullRequests.prefix(Self.batchSize)), token: token)
            result.checks += batch.checks
            problem = problem ?? batch.problem
            pullRequests.removeFirst(min(Self.batchSize, pullRequests.count))
        }
        if result.checks.isEmpty, let problem { throw problem }
        result.problem = problem
        return result
    }

    private func search(token: String) async throws -> ([PullRequest], problem: GitHubError?) {
        let search = GitHubPullRequestSearch(tokenProvider: tokenProvider, client: client)
        var found: [PullRequest] = []
        var problem: GitHubError?
        var start = PullRequestPageStart(size: Self.maxPullRequests)
        while true {
            // It asks for fewer when GitHub times out, so there can be more pages.
            let (page, size) = try await search.search(Self.query, from: start, token: token)
            found += page.data.pullRequests.filter { new in !found.contains { $0.id == new.id } }
            problem = problem ?? page.partialErrors.first.map(GitHubError.api)
            let info = page.data.search.pageInfo
            guard found.count < Self.maxPullRequests, info.hasNextPage, let cursor = info.endCursor else { break }
            start = PullRequestPageStart(cursor: cursor, size: size)
        }
        return (Array(found.prefix(Self.maxPullRequests)), problem)
    }

    /// One that GitHub can't answer for doesn't hold up the others.
    private func checks(of pullRequests: [PullRequest], token: String) async throws -> PullRequestChecksResult {
        do {
            let result: GraphQLResult<Response> = try await client.graphQL(
                Self.graphQL, variables: StatusVariables(ids: pullRequests.map(\.id)), token: token
            )
            let commits = Dictionary(
                result.data.nodes.compactMap { node in node?.id.flatMap { id in node?.commit.map { (id, $0) } } },
                uniquingKeysWith: { $1 }
            )
            return PullRequestChecksResult(
                checks: pullRequests.compactMap { pullRequest in
                    commits[pullRequest.id].map { PullRequestChecks(pullRequest: pullRequest, commit: $0.oid, state: $0.state) }
                },
                problem: result.partialErrors.first.map(GitHubError.api)
            )
        } catch GitHubError.unavailable where pullRequests.count > Self.minBatchSize {
            // Ask for each half on its own.
            let half = pullRequests.count / 2
            let first = try await checks(of: Array(pullRequests[..<half]), token: token)
            let second = try await checks(of: Array(pullRequests[half...]), token: token)
            return PullRequestChecksResult(checks: first.checks + second.checks, problem: first.problem ?? second.problem)
        } catch let error as GitHubError where error != .notLoggedIn {
            return PullRequestChecksResult(problem: error)
        }
    }

    /// Counts the checks by state, since the rollup's own state doesn't
    /// tell a failure from a cancelled run.
    static let graphQL = """
        query PullRequestChecks($ids: [ID!]!) {
          nodes(ids: $ids) {
            ... on PullRequest {
              id
              commits(last: 1) { nodes { commit { oid statusCheckRollup { contexts(first: 1) {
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

            var commit: Commit? { commits?.nodes?.compactMap { $0 }.last?.commit }
        }
        struct Commits: Decodable, Sendable { let nodes: [CommitNode?]? }
        struct CommitNode: Decodable, Sendable { let commit: Commit }
        struct Commit: Decodable, Sendable {
            let oid: String
            let statusCheckRollup: Rollup?

            var state: PullRequestChecks.State {
                let contexts = statusCheckRollup?.contexts
                let counts = (contexts?.checkRunCountsByState ?? []) + (contexts?.statusContextCountsByState ?? [])
                func count(_ states: Set<String>) -> Int {
                    counts.filter { states.contains($0.state) }.reduce(0) { $0 + $1.count }
                }
                let failed = count(PullRequestActivity.FailedCheck.states)
                if failed > 0 { return .failing(failed) }
                let isRunning = count(["IN_PROGRESS", "PENDING", "QUEUED", "WAITING", "EXPECTED"]) > 0
                return !isRunning && count(["SUCCESS"]) > 0 ? .passing : .other
            }
        }
        struct Rollup: Decodable, Sendable { let contexts: Contexts }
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
