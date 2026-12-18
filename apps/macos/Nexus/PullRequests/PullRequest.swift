import Foundation

nonisolated struct PullRequest: Identifiable, Hashable, Sendable {
    let id: String
    let number: Int
    let title: String
    let url: URL
    let repository: String
    let author: String
    let isDraft: Bool
    let review: ReviewStatus
    let checks: CheckStatus
    let updatedAt: Date

    /// Without its owner.
    var repositoryName: String { repository.split(separator: "/").last.map(String.init) ?? repository }
}

nonisolated enum ReviewStatus: Hashable, Sendable, CaseIterable {
    case approved
    case changesRequested
    case reviewRequired
    case none

    /// GitHub only sets `reviewDecision` when branch protection requires
    /// reviews, so without one this falls back to the latest reviews, then to
    /// pending review requests.
    init(decision: String?, latestReviewStates: [String], pendingRequests: Int) {
        switch decision {
        case "APPROVED": self = .approved
        case "CHANGES_REQUESTED": self = .changesRequested
        case "REVIEW_REQUIRED": self = .reviewRequired
        default:
            if latestReviewStates.contains("CHANGES_REQUESTED") {
                self = .changesRequested
            } else if latestReviewStates.contains("APPROVED") {
                self = .approved
            } else if pendingRequests > 0 {
                self = .reviewRequired
            } else {
                self = .none
            }
        }
    }
}

nonisolated enum CheckStatus: Hashable, Sendable, CaseIterable {
    case passing
    case failing
    case pending
    case none

    init(rollupState: String?) {
        switch rollupState {
        case "SUCCESS": self = .passing
        case "FAILURE", "ERROR": self = .failing
        case "PENDING", "EXPECTED": self = .pending
        default: self = .none
        }
    }
}
