import Foundation

nonisolated struct NotificationThread: Decodable, Equatable, Sendable {
    struct Subject: Decodable, Equatable, Sendable {
        let title: String
        let url: URL?
        let type: String
    }

    struct Repository: Decodable, Equatable, Sendable {
        let fullName: String
        let name: String

        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case name
        }
    }

    let id: String
    let reason: String
    let updatedAt: Date
    let subject: Subject
    let repository: Repository

    enum CodingKeys: String, CodingKey {
        case id, reason, subject, repository
        case updatedAt = "updated_at"
    }

    var pullRequest: CommentedPullRequest? {
        guard subject.type == "PullRequest",
              let reason = ThreadReason(rawValue: reason),
              let url = subject.url,
              url.pathComponents.dropLast().last == "pulls",
              let number = Int(url.lastPathComponent)
        else { return nil }
        return CommentedPullRequest(
            title: subject.title,
            repository: repository.fullName,
            repositoryName: repository.name,
            number: number,
            reason: reason
        )
    }
}

/// Review requests, CI and state changes are left out on purpose.
nonisolated enum ThreadReason: String, Sendable {
    case author
    case comment
    case mention
}

nonisolated struct CommentedPullRequest: Equatable, Sendable {
    let title: String
    let repository: String
    let repositoryName: String
    let number: Int
    let reason: ThreadReason

    var key: String { "\(repository)#\(number)" }
}

nonisolated struct GitHubUser: Decodable, Equatable, Sendable {
    let login: String
}

nonisolated struct IssueCommentPayload: Decodable, Sendable {
    let id: Int
    let user: GitHubUser?
    let body: String?
    let htmlURL: URL
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, user, body
        case htmlURL = "html_url"
        case createdAt = "created_at"
    }
}

nonisolated struct ReviewCommentPayload: Decodable, Sendable {
    let id: Int
    let user: GitHubUser?
    let body: String?
    let htmlURL: URL
    let createdAt: Date
    let inReplyToID: Int?

    enum CodingKeys: String, CodingKey {
        case id, user, body
        case htmlURL = "html_url"
        case createdAt = "created_at"
        case inReplyToID = "in_reply_to_id"
    }
}

nonisolated struct ReviewPayload: Decodable, Sendable {
    let id: Int
    let user: GitHubUser?
    let body: String?
    let state: String
    let htmlURL: URL
    let submittedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, user, body, state
        case htmlURL = "html_url"
        case submittedAt = "submitted_at"
    }
}

nonisolated struct PullRequestComment: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case comment
        case reviewComment(isReply: Bool)
        case review(ReviewVerdict)
    }

    enum ReviewVerdict: Equatable, Sendable {
        case approved, changesRequested, commented
    }

    /// Unique across the three lists, whose numeric IDs can collide.
    let id: String
    let kind: Kind
    let author: String
    let body: String
    let url: URL
    let createdAt: Date
    let pullRequest: CommentedPullRequest
}

nonisolated extension PullRequestComment {
    init?(_ payload: IssueCommentPayload, on pullRequest: CommentedPullRequest) {
        guard let author = payload.user?.login else { return nil }
        self.init(id: "issue-comment-\(payload.id)", kind: .comment, author: author, body: payload.body ?? "",
                  url: payload.htmlURL, createdAt: payload.createdAt, pullRequest: pullRequest)
    }

    init?(_ payload: ReviewCommentPayload, on pullRequest: CommentedPullRequest) {
        guard let author = payload.user?.login else { return nil }
        self.init(id: "review-comment-\(payload.id)", kind: .reviewComment(isReply: payload.inReplyToID != nil), author: author,
                  body: payload.body ?? "", url: payload.htmlURL, createdAt: payload.createdAt, pullRequest: pullRequest)
    }

    init?(_ payload: ReviewPayload, on pullRequest: CommentedPullRequest) {
        guard let author = payload.user?.login, let submittedAt = payload.submittedAt else { return nil }
        let body = payload.body ?? ""
        let verdict: ReviewVerdict
        switch payload.state {
        case "APPROVED": verdict = .approved
        case "CHANGES_REQUESTED": verdict = .changesRequested
        case "COMMENTED":
            // Posting a comment on a line of code also creates an empty
            // review. The review comment carries it, so skip the review.
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            verdict = .commented
        default:
            return nil
        }
        // An approval without a word only matters on my own PR.
        if pullRequest.reason != .author, body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        self.init(id: "review-\(payload.id)", kind: .review(verdict), author: author, body: body,
                  url: payload.htmlURL, createdAt: submittedAt, pullRequest: pullRequest)
    }
}
