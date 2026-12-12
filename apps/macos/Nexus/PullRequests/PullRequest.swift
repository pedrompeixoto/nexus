import Foundation

/// An open pull request, as one row of the Pull requests view shows it.
nonisolated struct PullRequest: Identifiable, Hashable, Sendable {
    /// GitHub's global node ID.
    let id: String
    let number: Int
    let title: String
    let url: URL
    /// `owner/name`.
    let repository: String
    let author: String
    let isDraft: Bool
    let review: ReviewStatus
    let checks: CheckStatus
    let updatedAt: Date
}

nonisolated enum ReviewStatus: Hashable, Sendable {
    case approved
    case changesRequested
    case reviewRequired
    /// No review decision, no reviews and no pending review requests.
    case none

    /// Maps GitHub's `reviewDecision`. GitHub only sets it when branch
    /// protection requires reviews, so without one this falls back to the
    /// latest reviews, then to pending review requests.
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

nonisolated enum CheckStatus: Hashable, Sendable {
    case passing
    case failing
    case pending
    /// The last commit has no checks or statuses.
    case none

    /// Maps the `statusCheckRollup.state` of the PR's last commit.
    init(rollupState: String?) {
        switch rollupState {
        case "SUCCESS": self = .passing
        case "FAILURE", "ERROR": self = .failing
        case "PENDING", "EXPECTED": self = .pending
        default: self = .none
        }
    }
}
