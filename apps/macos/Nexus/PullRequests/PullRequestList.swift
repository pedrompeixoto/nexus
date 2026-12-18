import Foundation

nonisolated enum PullRequestSection: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case mine
    case involved
}

/// Where a page starts. GitHub's own cursors are offsets, so a pull request
/// that closes or gets an update while the list is open would shift the rest
/// and make the next page skip some. Starting from an update time doesn't.
nonisolated struct PullRequestPageStart: Hashable, Codable, Sendable {
    /// Only pull requests last updated at this time or earlier.
    var updatedBy: Date?
    /// GitHub's cursor within `updatedBy`, for when a whole page has the same
    /// update time.
    var cursor: String?
    var size = GitHubPullRequestSearch.pageSize
}

nonisolated struct PullRequestPage: Equatable, Sendable {
    var start = PullRequestPageStart()
    var pullRequests: [PullRequest]
    /// How many pull requests match from `start.updatedBy` on, this page included.
    var matchCount: Int
    var next: PullRequestPageStart?
    var partialErrors: [String] = []
}

/// The loaded part of a section, newest update first.
nonisolated struct PullRequestList: Equatable, Codable, Sendable {
    private(set) var rows: [PullRequest] = []
    private(set) var total = 0
    private(set) var next: PullRequestPageStart?
    private(set) var partialErrors: [String] = []

    var hasMore: Bool { next != nil }

    init(_ page: PullRequestPage) {
        append(page)
    }

    /// Pages overlap at the update time they meet, and a pull request can move
    /// while the list is open. The newest copy of each one wins.
    mutating func append(_ page: PullRequestPage) {
        let pageIDs = Set(page.pullRequests.map(\.id))
        let kept = rows.filter { !pageIDs.contains($0.id) }
        rows = Self.sortedByUpdate(kept + Self.uniqued(page.pullRequests))
        next = page.next
        if hasMore {
            let newer = page.start.updatedBy.map { start in kept.count { $0.updatedAt > start } } ?? 0
            total = max(newer + page.matchCount, rows.count)
        } else {
            // GitHub also counts results it doesn't return, such as those in an
            // organization that enforces SAML.
            total = rows.count
        }
        partialErrors += page.partialErrors.filter { !partialErrors.contains($0) }
    }

    /// The first `count` rows, with the rest left to load as the next page.
    func prefix(_ count: Int) -> PullRequestList {
        guard rows.count > count, let last = rows.prefix(count).last else { return self }
        var list = self
        list.rows = Array(rows.prefix(count))
        // Starts at the last kept row's update time, so rows with the same
        // time aren't skipped. The overlap is dropped when the page loads.
        list.next = PullRequestPageStart(updatedBy: last.updatedAt)
        return list
    }

    /// Whether this list, loaded from the top, reaches as far down as `old`
    /// did, so replacing `old` with it keeps the reader's place.
    func reachesEnd(of old: PullRequestList?) -> Bool {
        guard let next, let oldest = old?.rows.last?.updatedAt else { return true }
        if let updatedBy = next.updatedBy, updatedBy < oldest { return true }
        return Set(old?.rows.map(\.id) ?? []).isSubset(of: rows.map(\.id))
    }

    /// Ties sort by ID, so rows don't swap places between refreshes.
    static func sortedByUpdate(_ pullRequests: [PullRequest]) -> [PullRequest] {
        pullRequests.sorted {
            $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id < $1.id
        }
    }

    static func uniqued(_ pullRequests: [PullRequest]) -> [PullRequest] {
        var seen = Set<String>()
        return pullRequests.filter { seen.insert($0.id).inserted }
    }
}
