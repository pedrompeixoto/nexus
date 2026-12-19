import Foundation

nonisolated enum DraftStatus: String, Hashable, Codable, Sendable, CaseIterable {
    case draft
    case ready
}

/// Which pull requests the list shows. They compare with the status a row's
/// badges show, not with GitHub's search, which knows less about reviews and
/// can disagree with the badges.
nonisolated struct PullRequestFilters: Equatable, Codable, Sendable {
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case checks, review, draft

        var id: Self { self }

        var title: String {
            switch self {
            case .checks: "CI"
            case .review: "Review"
            case .draft: "Draft"
            }
        }

        var options: [Option] {
            switch self {
            case .checks: CheckStatus.allCases.map(Option.checks)
            case .review: ReviewStatus.allCases.map(Option.review)
            case .draft: DraftStatus.allCases.map(Option.draft)
            }
        }
    }

    enum Option: Hashable, Identifiable, Sendable {
        case checks(CheckStatus)
        case review(ReviewStatus)
        case draft(DraftStatus)

        static let all = Group.allCases.flatMap(\.options)

        var group: Group {
            switch self {
            case .checks: .checks
            case .review: .review
            case .draft: .draft
            }
        }

        var id: String {
            switch self {
            case let .checks(status): "checks-\(status.rawValue)"
            case let .review(status): "review-\(status.rawValue)"
            case let .draft(status): "draft-\(status.rawValue)"
            }
        }

        var title: String {
            switch self {
            case .checks(.passing): "Passing"
            case .checks(.failing): "Failing"
            case .checks(.pending): "Pending"
            case .checks(.none): "No CI"
            case .review(.approved): "Approved"
            case .review(.changesRequested): "Changes requested"
            case .review(.reviewRequired): "Review required"
            case .review(.none): "No reviews"
            case .draft(.draft): "Drafts"
            case .draft(.ready): "Ready"
            }
        }
    }

    private(set) var checks: Set<CheckStatus> = []
    private(set) var review: Set<ReviewStatus> = []
    private(set) var draft: Set<DraftStatus> = []

    var isActive: Bool { !activeGroups.isEmpty }
    var activeGroups: [Group] { Group.allCases.filter { !active(in: $0).isEmpty } }

    func contains(_ option: Option) -> Bool {
        switch option {
        case let .checks(status): checks.contains(status)
        case let .review(status): review.contains(status)
        case let .draft(status): draft.contains(status)
        }
    }

    func active(in group: Group) -> [Option] { group.options.filter(contains) }

    mutating func toggle(_ option: Option) {
        switch option {
        case let .checks(status): checks.formSymmetricDifference([status])
        case let .review(status): review.formSymmetricDifference([status])
        case let .draft(status): draft.formSymmetricDifference([status])
        }
    }

    mutating func clear(_ group: Group) {
        switch group {
        case .checks: checks = []
        case .review: review = []
        case .draft: draft = []
        }
    }

    /// Nil when that depends on a status that hasn't loaded.
    func matches(_ pullRequest: PullRequest, _ status: PullRequestStatus?) -> Bool? {
        if !draft.isEmpty, !draft.contains(pullRequest.isDraft ? .draft : .ready) { return false }
        if checks.isEmpty, review.isEmpty { return true }
        guard let status else { return nil }
        return (checks.isEmpty || checks.contains(status.checks)) && (review.isEmpty || review.contains(status.review))
    }

    /// Such as "CI: Failing or Pending".
    func summary(of group: Group) -> String {
        "\(group.title): " + active(in: group).map(\.title).formatted(.list(type: .or).locale(Locale(identifier: "en_US")))
    }
}

extension PullRequestFilters {
    nonisolated static let key = "pullRequestFilters"

    nonisolated init(store: any SettingsStore) {
        self = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    nonisolated func save(to store: any SettingsStore) {
        store.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
