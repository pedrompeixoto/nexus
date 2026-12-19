import Foundation

/// What's typed in the search field. A pull request matches when its title,
/// repo, number or author contains each of the words.
nonisolated struct PullRequestQuery: Equatable, Sendable {
    let text: String
    private let words: [String]

    init(_ text: String = "") {
        self.text = text
        words = Self.folded(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var isActive: Bool { !words.isEmpty }

    func matches(_ pullRequest: PullRequest) -> Bool {
        let text = Self.folded("\(pullRequest.title)\n\(pullRequest.reference)\n@\(pullRequest.author)")
        return words.allSatisfy { text.contains($0) }
    }

    /// Asks GitHub for the same, as far as it can: it finds whole words, in
    /// the title or as a number. It has no partial words, and one author or
    /// repo that doesn't exist would leave it without results. Nil when
    /// there's nothing to ask for.
    var gitHubText: String? {
        // Quoted, so that nothing typed works as a filter, such as `is:closed`.
        let terms = text.split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0 != "\"" && $0 != "\\" } }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }
        let numbers = terms.map { Int($0.hasPrefix("#") ? String($0.dropFirst()) : $0) }
        let quoted = zip(terms, numbers).map { term, number in "\"\(number.map(String.init) ?? term)\"" }
        // `in:title` would leave the numbers out.
        let scope = numbers.contains { $0 != nil } ? [] : ["in:title"]
        return (quoted + scope).joined(separator: " ")
    }

    static func == (a: Self, b: Self) -> Bool { a.text == b.text }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
