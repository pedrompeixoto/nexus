import Foundation

nonisolated protocol PullRequestLoading: Sendable {
    func token() async throws -> String
    func page(of section: PullRequestSection, from start: PullRequestPageStart, token: String) async throws -> PullRequestPage
}

nonisolated struct GitHubPullRequestSearch: PullRequestLoading {
    /// GitHub allows 100, but with each PR's reviews and checks that can take
    /// longer than the 10 seconds it gives a query, and it answers 502.
    static let pageSize = 25
    static let minPageSize = 5

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()

    /// The sections can't overlap: one has only your own PRs, the other none.
    /// `involves:` leaves out review requests, so Involved asks for both in one
    /// search. That gives one order and one count to page through.
    static func query(for section: PullRequestSection, updatedBy: Date? = nil) -> String {
        let filter = switch section {
        case .mine: "author:@me"
        case .involved: "-author:@me (involves:@me OR review-requested:@me)"
        }
        let start = updatedBy.map { " updated:<=\($0.formatted(.iso8601))" } ?? ""
        return "is:pr is:open \(filter)\(start) sort:updated-desc"
    }

    func token() async throws -> String {
        try await tokenProvider.token()
    }

    func page(of section: PullRequestSection, from start: PullRequestPageStart, token: String) async throws -> PullRequestPage {
        var size = start.size
        while true {
            do {
                let result: GraphQLResult<SearchResponse> = try await client.graphQL(
                    Self.graphQL,
                    variables: SearchVariables(
                        query: Self.query(for: section, updatedBy: start.updatedBy),
                        first: size,
                        after: start.cursor
                    ),
                    token: token
                )
                let pullRequests = result.data.pullRequests
                return PullRequestPage(
                    start: start,
                    pullRequests: pullRequests,
                    matchCount: result.data.search.issueCount,
                    next: Self.next(after: pullRequests, result.data.search.pageInfo, start: start, size: size),
                    partialErrors: result.partialErrors
                )
            } catch GitHubError.unavailable where size > Self.minPageSize {
                // Ask for the same page again, with fewer PRs.
                size = max(size / 2, Self.minPageSize)
            }
        }
    }

    private static func next(
        after pullRequests: [PullRequest],
        _ pageInfo: SearchResponse.PageInfo,
        start: PullRequestPageStart,
        size: Int
    ) -> PullRequestPageStart? {
        guard pageInfo.hasNextPage else { return nil }
        if let oldest = pullRequests.map(\.updatedAt).min(), oldest < start.updatedBy ?? .distantFuture {
            return PullRequestPageStart(updatedBy: oldest, size: size)
        }
        return pageInfo.endCursor.map { PullRequestPageStart(updatedBy: start.updatedBy, cursor: $0, size: size) }
    }

    /// `ISSUE_ADVANCED` is the search that understands `OR` and parentheses.
    /// `ISSUE` finds nothing for them, without an error.
    static let graphQL = """
        query($query: String!, $first: Int!, $after: String) {
          search(query: $query, type: ISSUE_ADVANCED, first: $first, after: $after) {
            issueCount
            pageInfo { hasNextPage endCursor }
            nodes {
              ... on PullRequest {
                id
                number
                title
                url
                isDraft
                updatedAt
                reviewDecision
                author { login }
                repository { nameWithOwner }
                reviewRequests { totalCount }
                latestOpinionatedReviews(first: 20) { nodes { state } }
                commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
              }
            }
          }
        }
        """
}

nonisolated struct SearchVariables: Encodable, Sendable {
    let query: String
    let first: Int
    let after: String?
}

nonisolated struct SearchResponse: Decodable, Sendable {
    let search: Search

    struct Search: Decodable, Sendable {
        let issueCount: Int
        let pageInfo: PageInfo
        let nodes: [Node?]
    }

    struct PageInfo: Decodable, Sendable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    /// Results that aren't pull requests come back as `{}`.
    struct Node: Decodable, Sendable {
        let pullRequest: PullRequestNode?

        private enum Keys: String, CodingKey { case id }

        init(from decoder: any Decoder) throws {
            let hasID = try decoder.container(keyedBy: Keys.self).contains(.id)
            pullRequest = hasID ? try PullRequestNode(from: decoder) : nil
        }
    }

    struct PullRequestNode: Decodable, Sendable {
        let id: String
        let number: Int
        let title: String
        let url: URL
        let isDraft: Bool
        let updatedAt: Date
        let reviewDecision: String?
        let author: Login?
        let repository: Repository
        let reviewRequests: Count?
        let latestOpinionatedReviews: Connection<Review>?
        let commits: Connection<CommitNode>
    }

    struct Login: Decodable, Sendable { let login: String }
    struct Repository: Decodable, Sendable { let nameWithOwner: String }
    struct Count: Decodable, Sendable { let totalCount: Int }
    struct Connection<Item: Decodable & Sendable>: Decodable, Sendable { let nodes: [Item?]? }
    struct Review: Decodable, Sendable { let state: String }
    struct CommitNode: Decodable, Sendable { let commit: Commit }
    struct Commit: Decodable, Sendable { let statusCheckRollup: Rollup? }
    struct Rollup: Decodable, Sendable { let state: String }

    var pullRequests: [PullRequest] {
        search.nodes.compactMap { $0?.pullRequest.map(PullRequest.init) }
    }
}

extension PullRequest {
    nonisolated init(_ node: SearchResponse.PullRequestNode) {
        self.init(
            id: node.id,
            number: node.number,
            title: node.title,
            url: node.url,
            repository: node.repository.nameWithOwner,
            // A deleted account shows up as GitHub's "ghost" user.
            author: node.author?.login ?? "ghost",
            isDraft: node.isDraft,
            review: ReviewStatus(
                decision: node.reviewDecision,
                latestReviewStates: (node.latestOpinionatedReviews?.nodes ?? []).compactMap { $0?.state },
                pendingRequests: node.reviewRequests?.totalCount ?? 0
            ),
            checks: CheckStatus(
                rollupState: node.commits.nodes?.compactMap { $0 }.last?.commit.statusCheckRollup?.state
            ),
            updatedAt: node.updatedAt
        )
    }
}
