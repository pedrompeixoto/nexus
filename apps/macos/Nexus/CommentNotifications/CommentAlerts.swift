import Foundation

nonisolated enum CommentAlerts {
    static let maxIndividual = 3
    static let summaryURL = URL(string: "https://github.com/notifications")!
    static let excerptLength = 140

    static func alerts(for comments: [PullRequestComment], me: String) -> [Alert] {
        let sorted = comments.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        guard sorted.count > maxIndividual else {
            return sorted.map { alert(for: $0, me: me) }
        }
        return [summary(of: sorted)]
    }

    static func alert(for comment: PullRequestComment, me: String) -> Alert {
        let pr = comment.pullRequest
        let action = "\(comment.author) \(verb(for: comment, me: me)) \(pr.title)"
        let excerpt = excerpt(of: comment.body)
        return Alert(
            id: comment.id,
            title: action,
            subtitle: "\(pr.repository) #\(pr.number)",
            body: excerpt.isEmpty ? emptyBody(for: comment.kind) : excerpt,
            spokenText: "\(action) in \(pr.repositoryName)",
            url: comment.url,
            group: pr.key
        )
    }

    static func summary(of comments: [PullRequestComment]) -> Alert {
        let pullRequests = Set(comments.map(\.pullRequest.key)).count
        let title = "\(comments.count) new \(comments.count == 1 ? "comment" : "comments") on \(pullRequests) \(pullRequests == 1 ? "PR" : "PRs")"
        var authors: [String] = []
        for comment in comments where !authors.contains(comment.author) {
            authors.append(comment.author)
        }
        return Alert(
            id: "summary-" + comments.map(\.id).joined(separator: ","),
            title: title,
            body: "From \(list(authors)).",
            spokenText: title,
            url: summaryURL
        )
    }

    static func verb(for comment: PullRequestComment, me: String) -> String {
        if mentions(comment.body, login: me) { return "mentioned you on" }
        switch comment.kind {
        case .review(.approved): return "approved"
        case .review(.changesRequested): return "requested changes on"
        case .review(.commented): return "reviewed"
        case .reviewComment(isReply: true): return "replied on"
        case .comment, .reviewComment(isReply: false):
            return comment.pullRequest.reason == .comment ? "replied on" : "commented on"
        }
    }

    static func mentions(_ body: String, login: String) -> Bool {
        guard !login.isEmpty else { return false }
        // A login can hold letters, digits and hyphens, so "@ana" isn't a
        // mention of "ana-dev", and an email address isn't a mention at all.
        let loginCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        var searchRange = body.startIndex ..< body.endIndex
        while let match = body.range(of: "@" + login, options: .caseInsensitive, range: searchRange) {
            let before = match.lowerBound == body.startIndex ? nil : body[body.index(before: match.lowerBound)]
            let after = match.upperBound == body.endIndex ? nil : body[match.upperBound]
            let isWordBefore = before.map { $0.unicodeScalars.allSatisfy(loginCharacters.contains) } ?? false
            let isWordAfter = after.map { $0.unicodeScalars.allSatisfy(loginCharacters.contains) } ?? false
            if !isWordBefore, !isWordAfter { return true }
            searchRange = match.upperBound ..< body.endIndex
        }
        return false
    }

    static func excerpt(of body: String) -> String {
        let lines = body.components(separatedBy: .newlines)
        let ownLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
        let text = (ownLines.joined(separator: " ").isBlank ? lines : ownLines)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard text.count > excerptLength else { return text }
        return text.prefix(excerptLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func emptyBody(for kind: PullRequestComment.Kind) -> String {
        switch kind {
        case .review(.approved): "Approved these changes."
        case .review(.changesRequested): "Requested changes."
        default: "Left a comment."
        }
    }

    /// The names as words. With more than three, the rest is a number.
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default:
            let others = names.count - 2
            return "\(names[0]), \(names[1]) and \(others) others"
        }
    }
}

private extension String {
    nonisolated var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
