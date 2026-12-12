import Foundation

nonisolated struct PullRequestSections: Equatable, Sendable {
    var mine: [PullRequest]
    var involved: [PullRequest]

    var isEmpty: Bool { mine.isEmpty && involved.isEmpty }

    var all: [PullRequest] { mine + involved }

    /// The `involves:` and `review-requested:` searches overlap, and both can
    /// overlap Mine.
    init(mine: [PullRequest], involved: [PullRequest], reviewRequested: [PullRequest]) {
        let mine = Self.uniqued(mine)
        let mineIDs = Set(mine.map(\.id))
        self.mine = Self.sortedByUpdate(mine)
        self.involved = Self.sortedByUpdate(
            Self.uniqued(involved + reviewRequested).filter { !mineIDs.contains($0.id) }
        )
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
