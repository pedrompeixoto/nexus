import Foundation

/// What a babysitter looks for on a pull request: its failed checks and its
/// latest comments, with whether it's still open.
nonisolated struct PullRequestActivity: Equatable, Sendable {
    struct FailedCheck: Equatable, Sendable {
        /// How GitHub says that a check run or a status failed. A cancelled one didn't.
        static let states: Set = ["FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "ERROR"]

        let name: String
        let url: URL?
        /// When it failed.
        var date: Date?

        /// The GitHub Actions run, for its log. Other CI only has the link.
        var run: String? { url?.path().firstMatch(of: /\/actions\/runs\/([0-9]+)/).map { String($0.1) } }
    }

    struct Comment: Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            case comment
            /// On a line of the changes.
            case reviewComment = "review_comment"
            case review
        }

        let id: String
        let kind: Kind
        let author: String
        let body: String
        let url: URL
        /// When others could first see it. A review's comments are written
        /// before the review is submitted.
        let date: Date
        var path: String?
        var line: Int?
        var requestsChanges = false

        /// Unique across the kinds, whose IDs can collide.
        var key: String { "\(kind.rawValue)-\(id)" }
    }

    var isOpen: Bool
    var commit: String
    /// Where a fix is pushed. The repository is nil when the fork is gone.
    var branch: String
    var headRepository: String?
    var failedChecks: [FailedCheck] = []
    /// By others, oldest first.
    var comments: [Comment] = []
}

/// What the agent gets: everything new since the last one.
nonisolated struct BabysitEvent: Encodable, Equatable, Sendable {
    struct Check: Encodable, Equatable, Sendable {
        let name: String
        let url: URL?
        let run: String?
    }

    struct Comment: Encodable, Equatable, Sendable {
        let id: String
        let kind: PullRequestActivity.Comment.Kind
        let author: String
        let url: URL
        let path: String?
        let line: Int?
        let requestsChanges: Bool
        let body: String

        enum CodingKeys: String, CodingKey {
            case id, kind, author, url, path, line, body
            case requestsChanges = "requests_changes"
        }
    }

    let commit: String
    let failedChecks: [Check]
    let comments: [Comment]

    enum CodingKeys: String, CodingKey {
        case commit, comments
        case failedChecks = "failed_checks"
    }

    var json: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self) + Data("\n".utf8)
        }
    }
}

/// What a babysitter has raised, so it never raises the same thing twice.
nonisolated struct BabysitLog: Equatable, Codable, Sendable {
    private(set) var seen: Set<String> = []
    /// The date of the newest comment when babysitting started. GitHub only
    /// gives the last comments, so when one is deleted, one from before that
    /// may turn up again.
    private(set) var since: Date?
    private(set) var hasStarted = false

    /// Checks that already failed are raised at the start, but older comments
    /// aren't. A check that fails again on the same commit is the same failure.
    mutating func event(for activity: PullRequestActivity) -> BabysitEvent? {
        if !hasStarted {
            hasStarted = true
            seen.formUnion(activity.comments.map(\.key))
            since = activity.comments.map(\.date).max()
        }
        let checks = activity.failedChecks.filter { seen.insert("check-\(activity.commit)-\($0.name)").inserted }
        let comments = activity.comments.filter { comment in
            since.map { comment.date >= $0 } ?? true && seen.insert(comment.key).inserted
        }
        guard !checks.isEmpty || !comments.isEmpty else { return nil }
        return BabysitEvent(
            commit: activity.commit,
            failedChecks: checks.map { BabysitEvent.Check(name: $0.name, url: $0.url, run: $0.run) },
            comments: comments.map {
                BabysitEvent.Comment(
                    id: $0.id, kind: $0.kind, author: $0.author, url: $0.url, path: $0.path, line: $0.line,
                    requestsChanges: $0.requestsChanges, body: $0.body
                )
            }
        )
    }
}

nonisolated protocol PullRequestActivityLoading: Sendable {
    func activity(of number: Int, in repository: String) async throws -> PullRequestActivity
}

nonisolated struct GitHubPullRequestActivity: PullRequestActivityLoading {
    static let maxCheckPages = 10

    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()
    /// Off for only the checks, which GitHub answers faster.
    var includesComments = true

    func activity(of number: Int, in repository: String) async throws -> PullRequestActivity {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw GitHubError.api("\(repository) isn't a repository.") }
        let token = try await tokenProvider.token()
        var variables = Variables(owner: parts[0], name: parts[1], number: number, includesComments: includesComments)
        var (activity, next) = try await page(variables, token: token)
        for _ in 1 ..< Self.maxCheckPages {
            guard let cursor = next else { break }
            variables.checksAfter = cursor
            let (more, cursorAfter) = try await page(variables, token: token)
            // A push in between starts the checks over, which the next look gets.
            guard more.commit == activity.commit else { break }
            activity.failedChecks += more.failedChecks
            next = cursorAfter
        }
        return activity
    }

    private func page(_ variables: Variables, token: String) async throws -> (PullRequestActivity, next: String?) {
        let result: GraphQLResult<Response> = try await client.graphQL(Self.graphQL, variables: variables, token: token)
        guard let pullRequest = result.data.repository?.pullRequest else {
            throw GitHubError.api(result.partialErrors.first ?? "GitHub can't find \(variables.owner)/\(variables.name)#\(variables.number).")
        }
        return (pullRequest.activity(me: result.data.viewer.login), pullRequest.nextChecks)
    }

    private struct Variables: Encodable, Sendable {
        let owner: String
        let name: String
        let number: Int
        let includesComments: Bool
        var checksAfter: String?
    }

    static let graphQL = """
    query PullRequestActivity($owner: String!, $name: String!, $number: Int!, $includesComments: Boolean!, $checksAfter: String) {
      viewer { login }
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          state
          headRefName
          headRepository { nameWithOwner }
          commits(last: 1) { nodes { commit { oid statusCheckRollup { contexts(first: 100, after: $checksAfter) {
            pageInfo { hasNextPage endCursor }
            nodes {
              ... on CheckRun { name conclusion detailsUrl completedAt }
              ... on StatusContext { context state targetUrl createdAt }
            }
          } } } } }
          comments(last: 50) @include(if: $includesComments) { nodes { fullDatabaseId author { login } body url createdAt } }
          reviews(last: 50) @include(if: $includesComments) { nodes { fullDatabaseId state author { login } body url submittedAt
            comments(first: 50) { nodes { fullDatabaseId author { login } body url path line } } } }
        }
      }
    }
    """

    private struct Response: Decodable, Sendable {
        let viewer: User
        let repository: Repository?
    }

    private struct User: Decodable, Sendable { let login: String }
    private struct Nodes<Node: Decodable & Sendable>: Decodable, Sendable { let nodes: [Node] }
    private struct Repository: Decodable, Sendable { let pullRequest: PullRequestNode? }

    private struct PullRequestNode: Decodable, Sendable {
        struct HeadRepository: Decodable, Sendable { let nameWithOwner: String }
        struct CommitNode: Decodable, Sendable { let commit: Commit }
        struct Commit: Decodable, Sendable {
            let oid: String
            let statusCheckRollup: Rollup?
        }
        struct Rollup: Decodable, Sendable { let contexts: Contexts }
        struct Contexts: Decodable, Sendable {
            struct PageInfo: Decodable, Sendable {
                let hasNextPage: Bool
                let endCursor: String?
            }
            let pageInfo: PageInfo
            let nodes: [Check]
        }
        /// A check run, or a status from CI that uses the older API.
        struct Check: Decodable, Sendable {
            let name: String?
            let conclusion: String?
            let detailsUrl: String?
            let context: String?
            let state: String?
            let targetUrl: String?
            let completedAt: Date?
            let createdAt: Date?

            var failure: PullRequestActivity.FailedCheck? {
                guard PullRequestActivity.FailedCheck.states.contains(conclusion ?? state ?? ""),
                      let name = name ?? context
                else { return nil }
                return PullRequestActivity.FailedCheck(
                    name: name, url: (detailsUrl ?? targetUrl).flatMap(URL.init(string:)), date: completedAt ?? createdAt
                )
            }
        }
        struct Comment: Decodable, Sendable {
            let fullDatabaseId: String
            let author: User?
            let body: String
            let url: URL
            let createdAt: Date?
            let path: String?
            let line: Int?
        }
        struct Review: Decodable, Sendable {
            let fullDatabaseId: String
            let state: String
            let author: User?
            let body: String
            let url: URL
            let submittedAt: Date?
            let comments: Nodes<Comment>
        }

        let state: String
        let headRefName: String
        let headRepository: HeadRepository?
        let commits: Nodes<CommitNode>
        /// Nil when they weren't asked for.
        let comments: Nodes<Comment>?
        let reviews: Nodes<Review>?

        var nextChecks: String? {
            let page = commits.nodes.last?.commit.statusCheckRollup?.contexts.pageInfo
            return page?.hasNextPage == true ? page?.endCursor : nil
        }

        func activity(me: String) -> PullRequestActivity {
            var comments = (comments?.nodes ?? []).compactMap { comment in
                comment.createdAt.flatMap { Self.comment(comment.fullDatabaseId, .comment, comment.author, comment.body, comment.url, $0) }
            }
            // A review without a date isn't submitted yet.
            for review in reviews?.nodes ?? [] {
                guard let date = review.submittedAt else { continue }
                if var summary = Self.comment(review.fullDatabaseId, .review, review.author, review.body, review.url, date) {
                    summary.requestsChanges = review.state == "CHANGES_REQUESTED"
                    comments.append(summary)
                }
                comments += review.comments.nodes.compactMap { comment in
                    var item = Self.comment(comment.fullDatabaseId, .reviewComment, comment.author, comment.body, comment.url, date)
                    item?.path = comment.path
                    item?.line = comment.line
                    return item
                }
            }
            let commit = commits.nodes.last?.commit
            return PullRequestActivity(
                isOpen: state == "OPEN", commit: commit?.oid ?? "", branch: headRefName, headRepository: headRepository?.nameWithOwner,
                failedChecks: commit?.statusCheckRollup?.contexts.nodes.compactMap(\.failure) ?? [],
                comments: comments
                    .filter { $0.author.caseInsensitiveCompare(me) != .orderedSame }
                    .sorted { ($0.date, $0.key) < ($1.date, $1.key) }
            )
        }

        /// Nil if it says nothing, such as an approval without a word.
        private static func comment(
            _ id: String, _ kind: PullRequestActivity.Comment.Kind, _ author: User?, _ body: String, _ url: URL, _ date: Date
        ) -> PullRequestActivity.Comment? {
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // GitHub shows a deleted account as "ghost".
            return PullRequestActivity.Comment(id: id, kind: kind, author: author?.login ?? "ghost", body: body, url: url, date: date)
        }
    }
}
