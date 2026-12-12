import Foundation

/// The two sections of the Pull requests view.
nonisolated struct PullRequestSections: Equatable, Sendable {
    /// Open PRs I authored, newest update first.
    var mine: [PullRequest]
    /// Open PRs by other people that involve me, newest update first.
    var involved: [PullRequest]

    var isEmpty: Bool { mine.isEmpty && involved.isEmpty }

    /// Every row in display order: Mine, then Involved.
    var all: [PullRequest] { mine + involved }

    /// Builds the sections from the three search results. Involved merges the
    /// `involves:` and `review-requested:` searches, drops duplicates by ID,
    /// and drops anything already in Mine, so no PR shows up twice.
    init(mine: [PullRequest], involved: [PullRequest], reviewRequested: [PullRequest]) {
        let mine = Self.uniqued(mine)
        let mineIDs = Set(mine.map(\.id))
        self.mine = Self.sortedByUpdate(mine)
        self.involved = Self.sortedByUpdate(
            Self.uniqued(involved + reviewRequested).filter { !mineIDs.contains($0.id) }
        )
    }

    /// Newest update first. Ties keep a stable order by ID.
    static func sortedByUpdate(_ pullRequests: [PullRequest]) -> [PullRequest] {
        pullRequests.sorted {
            $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id < $1.id
        }
    }

    /// Keeps the first PR with each ID.
    static func uniqued(_ pullRequests: [PullRequest]) -> [PullRequest] {
        var seen = Set<String>()
        return pullRequests.filter { seen.insert($0.id).inserted }
    }
}
