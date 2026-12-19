import Foundation

/// Where a reply goes on GitHub.
nonisolated enum CommentPlace: Equatable, Sendable {
    case line(path: String, line: Int)
    /// For a line that the pull request doesn't change, which can't have a comment.
    case file(path: String)
    case pullRequest
}

/// What a pull request changes, as of the reviewed commit.
nonisolated struct ReviewedChanges: Equatable, Sendable {
    /// The pull request's latest commit now.
    var headSHA: String
    /// For each changed file, the lines GitHub takes comments on.
    var lines: [String: Set<Int>]

    func place(for finding: ReviewFinding) -> CommentPlace {
        guard !finding.commentsOnPullRequest, let file = finding.file, let lines = lines[file] else { return .pullRequest }
        if let line = finding.line, lines.contains(line) { return .line(path: file, line: line) }
        return .file(path: file)
    }

    /// The new file's lines in a diff: the added ones and the ones around them.
    static func lines(inPatch patch: String) -> Set<Int> {
        var lines: Set<Int> = []
        var next: Int?
        for row in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            if let hunk = row.prefixMatch(of: /@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/) {
                next = Int(hunk.1)
            } else if let line = next, row.hasPrefix("+") || row.hasPrefix(" ") {
                lines.insert(line)
                next = line + 1
            }
        }
        return lines
    }
}

nonisolated extension ReviewFinding {
    /// Exactly what's posted. Where GitHub doesn't show the line, it says it first.
    func comment(at place: CommentPlace) -> String {
        let reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = commentPrefix(at: place) else { return reply }
        return "\(prefix)\n\n\(reply)"
    }

    func commentPrefix(at place: CommentPlace) -> String? {
        if case .line = place { return nil }
        if case .file = place, line == nil { return nil }
        return location.map { "`\($0)`" }
    }
}

nonisolated protocol ReviewCommenting: Sendable {
    func changes(of target: ReviewTarget) async throws -> ReviewedChanges
    /// Returns the new comment's page.
    func post(_ body: String, at place: CommentPlace, of target: ReviewTarget) async throws -> URL
}

nonisolated struct GitHubReviewComments: ReviewCommenting {
    var tokenProvider: any GitHubTokenProviding = GHCLI()
    var client = GitHubClient()

    func changes(of target: ReviewTarget) async throws -> ReviewedChanges {
        struct PullRequest: Decodable, Sendable {
            struct Commit: Decodable, Sendable { let sha: String }
            let head: Commit
            let base: Commit
        }
        struct Comparison: Decodable, Sendable {
            struct File: Decodable, Sendable {
                let filename: String
                /// Missing for binary and very large files.
                let patch: String?
            }
            let files: [File]?
        }
        let token = try await tokenProvider.token()
        let repository = Self.url(of: target)
        let pullRequest: PullRequest = try await client.get(repository.appending(path: "pulls/\(target.number)"), token: token)
        // The same diff as the pull request's, but at the commit that was reviewed.
        let files: [Comparison.File]
        do {
            let comparison: Comparison = try await client.get(
                repository.appending(path: "compare/\(pullRequest.base.sha)...\(target.headSHA)"), token: token
            )
            files = comparison.files ?? []
        } catch GitHubError.api {
            // Such as a commit that's gone after a force-push. Comments can still go on the pull request.
            files = []
        }
        return ReviewedChanges(
            headSHA: pullRequest.head.sha,
            lines: Dictionary(
                files.map { ($0.filename, ReviewedChanges.lines(inPatch: $0.patch ?? "")) }, uniquingKeysWith: { $1 }
            )
        )
    }

    func post(_ body: String, at place: CommentPlace, of target: ReviewTarget) async throws -> URL {
        struct Comment: Encodable, Sendable {
            let body: String
            var commitID: String?
            var path: String?
            var line: Int?
            var side: String?
            var subjectType: String?

            enum CodingKeys: String, CodingKey {
                case body, path, line, side
                case commitID = "commit_id"
                case subjectType = "subject_type"
            }
        }
        struct Posted: Decodable, Sendable {
            let url: URL

            enum CodingKeys: String, CodingKey { case url = "html_url" }
        }
        let token = try await tokenProvider.token()
        let repository = Self.url(of: target)
        let comments = repository.appending(path: "pulls/\(target.number)/comments")
        let posted: Posted = switch place {
        case let .line(path, line):
            try await client.post(
                Comment(body: body, commitID: target.headSHA, path: path, line: line, side: "RIGHT"), to: comments, token: token
            )
        case let .file(path):
            try await client.post(Comment(body: body, commitID: target.headSHA, path: path, subjectType: "file"), to: comments, token: token)
        case .pullRequest:
            try await client.post(Comment(body: body), to: repository.appending(path: "issues/\(target.number)/comments"), token: token)
        }
        return posted.url
    }

    private static func url(of target: ReviewTarget) -> URL {
        GitHubClient.restBase.appending(path: "repos/\(target.repository)")
    }
}
