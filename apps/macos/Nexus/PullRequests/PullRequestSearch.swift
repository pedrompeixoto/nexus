import Foundation

nonisolated protocol PullRequestLoading: Sendable {
    /// The signed-in account, read without the network. Nil when it can't be told.
    func login() async -> String?
    func token() async throws -> String
    func page(of section: PullRequestSection, from start: PullRequestPageStart, token: String) async throws -> PullRequestPage
    /// The newest open ones of the section that match `text`, in GitHub's search syntax.
    func matches(_ text: String, in section: PullRequestSection, token: String) async throws -> [PullRequest]
    /// GitHub leaves out the pull requests it can't find.
    func statuses(of ids: [PullRequest.ID], token: String) async throws -> [PullRequest.ID: PullRequestStatus]
}

nonisolated struct GitHubPullRequestSearch: PullRequestLoading {
    /// GitHub allows 100. A page's review and CI status load separately, and
    /// for 100 pull requests they can take longer than the 10 seconds GitHub
    /// gives a query, and it answers 502.
    static let pageSize = 25
    static let minPageSize = 5

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var accountProvider: any GitHubAccountProviding = GHCLI()
    var client = GitHubClient()

    /// The sections can't overlap: one has only your own PRs, the other none.
    /// `involves:` leaves out review requests, so Involved asks for both in one
    /// search. That gives one order and one count to page through.
    static func query(for section: PullRequestSection, matching text: String? = nil, updatedBy: Date? = nil) -> String {
        let filter = switch section {
        case .mine: "author:@me"
        case .involved: "-author:@me (involves:@me OR review-requested:@me)"
        }
        let start = updatedBy.map { " updated:<=\($0.formatted(.iso8601))" } ?? ""
        let text = text.map { " \($0)" } ?? ""
        return "is:pr is:open \(filter)\(text)\(start) sort:updated-desc"
    }

    func login() async -> String? {
        await accountProvider.login()
    }

    func token() async throws -> String {
        try await tokenProvider.token()
    }

    func page(of section: PullRequestSection, from start: PullRequestPageStart, token: String) async throws -> PullRequestPage {
        let query = Self.query(for: section, updatedBy: start.updatedBy)
        let (result, size) = try await search(query, from: start, token: token)
        let pullRequests = result.data.pullRequests
        return PullRequestPage(
            start: start,
            pullRequests: pullRequests,
            matchCount: result.data.search.issueCount,
            next: Self.next(after: pullRequests, result.data.search.pageInfo, start: start, size: size),
            partialErrors: result.partialErrors
        )
    }

    func matches(_ text: String, in section: PullRequestSection, token: String) async throws -> [PullRequest] {
        let query = Self.query(for: section, matching: text)
        return try await search(query, from: PullRequestPageStart(), token: token).result.data.pullRequests
    }

    /// Also returns how many it asked for in the end.
    private func search(
        _ query: String, from start: PullRequestPageStart, token: String
    ) async throws -> (result: GraphQLResult<SearchResponse>, size: Int) {
        var size = start.size
        while true {
            do {
                let variables = SearchVariables(query: query, first: size, after: start.cursor)
                return (try await client.graphQL(Self.graphQL, variables: variables, token: token), size)
            } catch GitHubError.unavailable where size > Self.minPageSize {
                // Ask for the same page again, with fewer PRs.
                size = max(size / 2, Self.minPageSize)
            }
        }
    }

    func statuses(of ids: [PullRequest.ID], token: String) async throws -> [PullRequest.ID: PullRequestStatus] {
        guard !ids.isEmpty else { return [:] }
        do {
            let result: GraphQLResult<StatusResponse> = try await client.graphQL(
                Self.statusGraphQL,
                variables: StatusVariables(ids: ids),
                token: token
            )
            return result.data.statuses
        } catch GitHubError.unavailable where ids.count > Self.minPageSize {
            // Ask for each half on its own.
            let half = ids.count / 2
            async let first = statuses(of: Array(ids[..<half]), token: token)
            async let second = statuses(of: Array(ids[half...]), token: token)
            return try await first.merging(second) { $1 }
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
                author { login }
                repository { nameWithOwner }
              }
            }
          }
        }
        """

    /// The fields that make the search slow, for pull requests already found.
    static let statusGraphQL = """
        query($ids: [ID!]!) {
          nodes(ids: $ids) {
            ... on PullRequest {
              id
              reviewDecision
              reviewRequests { totalCount }
              latestOpinionatedReviews(first: 20) { nodes { state } }
              commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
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
        let author: Login?
        let repository: Repository
    }

    struct Login: Decodable, Sendable { let login: String }
    struct Repository: Decodable, Sendable { let nameWithOwner: String }

    var pullRequests: [PullRequest] {
        search.nodes.compactMap { $0?.pullRequest.map(PullRequest.init) }
    }
}

nonisolated struct StatusVariables: Encodable, Sendable {
    let ids: [String]
}

nonisolated struct StatusResponse: Decodable, Sendable {
    /// Null for an ID GitHub can't find, and `{}` for one that isn't a pull request.
    let nodes: [Node?]

    struct Node: Decodable, Sendable {
        let status: StatusNode?

        private enum Keys: String, CodingKey { case id }

        init(from decoder: any Decoder) throws {
            let hasID = try decoder.container(keyedBy: Keys.self).contains(.id)
            status = hasID ? try StatusNode(from: decoder) : nil
        }
    }

    struct StatusNode: Decodable, Sendable {
        let id: String
        let reviewDecision: String?
        let reviewRequests: Count?
        let latestOpinionatedReviews: Connection<Review>?
        let commits: Connection<CommitNode>
    }

    struct Count: Decodable, Sendable { let totalCount: Int }
    struct Connection<Item: Decodable & Sendable>: Decodable, Sendable { let nodes: [Item?]? }
    struct Review: Decodable, Sendable { let state: String }
    struct CommitNode: Decodable, Sendable { let commit: Commit }
    struct Commit: Decodable, Sendable { let statusCheckRollup: Rollup? }
    struct Rollup: Decodable, Sendable { let state: String }

    var statuses: [PullRequest.ID: PullRequestStatus] {
        Dictionary(
            nodes.compactMap { $0?.status }.map { ($0.id, PullRequestStatus($0)) },
            uniquingKeysWith: { $1 }
        )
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
            updatedAt: node.updatedAt
        )
    }
}

extension PullRequestStatus {
    nonisolated init(_ node: StatusResponse.StatusNode) {
        self.init(
            review: ReviewStatus(
                decision: node.reviewDecision,
                latestReviewStates: (node.latestOpinionatedReviews?.nodes ?? []).compactMap { $0?.state },
                pendingRequests: node.reviewRequests?.totalCount ?? 0
            ),
            checks: CheckStatus(
                rollupState: node.commits.nodes?.compactMap { $0 }.last?.commit.statusCheckRollup?.state
            )
        )
    }
}
