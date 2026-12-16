import Foundation

nonisolated struct PullRequestLoad: Equatable, Sendable {
    var sections: PullRequestSections
    var partialErrors: [String] = []
}

nonisolated protocol PullRequestLoading: Sendable {
    func load() async throws -> PullRequestLoad
}

nonisolated struct GitHubPullRequestSearch: PullRequestLoading {
    static let mineQuery = "is:pr is:open author:@me"
    static let involvedQuery = "is:pr is:open involves:@me -author:@me"
    static let reviewRequestedQuery = "is:pr is:open review-requested:@me -author:@me"

    /// GitHub search returns at most 1,000 results.
    static let maxResults = 1000
    /// GitHub allows 100, but with each PR's reviews and checks that can take
    /// longer than the 10 seconds it gives a query, and it answers 502.
    static let pageSize = 25
    static let minPageSize = 5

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

    func search(_ query: String, token: String) async throws -> (pullRequests: [PullRequest], partialErrors: [String]) {
        var results: [PullRequest] = []
        var partialErrors: [String] = []
        var cursor: String?
        var pageSize = Self.pageSize
        var requested = 0
        while requested < Self.maxResults {
            let page: GraphQLResult<SearchResponse>
            do {
                page = try await client.graphQL(
                    Self.graphQL,
                    variables: SearchVariables(query: query, first: pageSize, after: cursor),
                    token: token
                )
            } catch GitHubError.unavailable where pageSize > Self.minPageSize {
                // Ask for the same page again, with fewer PRs.
                pageSize = max(pageSize / 2, Self.minPageSize)
                continue
            }
            requested += pageSize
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
