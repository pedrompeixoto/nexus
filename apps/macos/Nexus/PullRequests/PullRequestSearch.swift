import Foundation

/// What one load of the Pull requests view found.
nonisolated struct PullRequestLoad: Equatable, Sendable {
    var sections: PullRequestSections
    /// GitHub's messages for results it couldn't return, such as repos of an
    /// organization that enforces SAML. Without duplicates, in order.
    var partialErrors: [String] = []
}

/// Loads the Pull requests view's sections. A protocol so the view model can
/// be tested without GitHub.
nonisolated protocol PullRequestLoading: Sendable {
    func load() async throws -> PullRequestLoad
}

/// Loads the sections with GitHub's GraphQL search, one search per query,
/// across every repo the account can access.
nonisolated struct GitHubPullRequestSearch: PullRequestLoading {
    static let mineQuery = "is:pr is:open author:@me"
    static let involvedQuery = "is:pr is:open involves:@me -author:@me"
    static let reviewRequestedQuery = "is:pr is:open review-requested:@me -author:@me"

    /// GitHub search returns at most 1,000 results: 10 pages of 100.
    static let pageSize = 100
    static let maxPages = 10

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()

    func load() async throws -> PullRequestLoad {
        let token = try await tokenProvider.token()
        async let mine = search(Self.mineQuery, token: token)
        async let involved = search(Self.involvedQuery, token: token)
        async let requested = search(Self.reviewRequestedQuery, token: token)
        let (m, i, r) = try await (mine, involved, requested)
        var seen = Set<String>()
        return PullRequestLoad(
            sections: PullRequestSections(mine: m.pullRequests, involved: i.pullRequests, reviewRequested: r.pullRequests),
            partialErrors: (m.partialErrors + i.partialErrors + r.partialErrors).filter { seen.insert($0).inserted }
        )
    }

    /// Every open PR the query matches, following pages, plus GitHub's
    /// messages for anything it left out.
    func search(_ query: String, token: String) async throws -> (pullRequests: [PullRequest], partialErrors: [String]) {
        var results: [PullRequest] = []
        var partialErrors: [String] = []
        var cursor: String?
        for _ in 0 ..< Self.maxPages {
            let page: GraphQLResult<SearchResponse> = try await client.graphQL(
                Self.graphQL,
                variables: SearchVariables(query: query, first: Self.pageSize, after: cursor),
                token: token
            )
            results += page.data.pullRequests
            partialErrors += page.partialErrors
            let pageInfo = page.data.search.pageInfo
            guard pageInfo.hasNextPage, let next = pageInfo.endCursor else { break }
            cursor = next
        }
        return (results, partialErrors)
    }

    static let graphQL = """
        query($query: String!, $first: Int!, $after: String) {
          search(query: $query, type: ISSUE, first: $first, after: $after) {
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

/// The `data` of the search query above.
nonisolated struct SearchResponse: Decodable, Sendable {
    let search: Search

    struct Search: Decodable, Sendable {
        let pageInfo: PageInfo
        let nodes: [Node?]
    }

    struct PageInfo: Decodable, Sendable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    /// A search result. Results that aren't pull requests come back as `{}`.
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
