import Foundation

/// What can be done with a pull request's local review.
nonisolated enum ReviewAction: Hashable, Sendable {
    case start
    /// Throws a finished review away first, so it asks.
    case startAgain
    case stop
    case openSession
    case draftReplies
    case chooseFolder
    /// Deletes a finished review, so it asks.
    case remove

    /// Everything on offer, the most useful first.
    static func available(for review: Review?) -> [ReviewAction] {
        guard let review else { return [.start, .chooseFolder] }
        if review.isRunning { return (review.canOpenSession ? [.openSession] : []) + [.stop] }
        if review.status == .ready { return [.draftReplies, .openSession, .startAgain, .remove] }
        let others: [ReviewAction] = (review.canOpenSession ? [.openSession] : []) + [.start, .chooseFolder, .remove]
        let first: ReviewAction = switch review.fix {
        case .chooseFolder: .chooseFolder
        case .openSession: .openSession
        case .installClaude, .retry, nil: .start
        }
        return [first] + others.filter { $0 != first }
    }

    /// The single-key shortcuts of the list: r, d, t and x.
    static func action(for key: String, review: Review?) -> ReviewAction? {
        let candidates: [ReviewAction] = switch key {
        case "r": [.start, .startAgain]
        case "d": [.draftReplies]
        case "t": [.openSession]
        case "x": [.stop, .remove]
        default: []
        }
        return candidates.first(where: available(for: review).contains)
    }

    /// Only a finished review has something to lose.
    func asks(for review: Review?) -> Bool {
        (self == .startAgain || self == .remove) && review?.status == .ready
    }

    /// `terminal` is the one the session would open in, if it isn't open.
    func title(for review: Review?, in terminal: TerminalApp) -> String {
        switch self {
        case .start: review == nil ? "Review with Claude" : "Retry Review"
        case .startAgain: "Review Again"
        case .stop: "Stop Review"
        case .openSession: "Open Review in \((review?.openTerminal ?? terminal).name)"
        case .draftReplies: "Draft Replies"
        case .chooseFolder: "Choose Local Folder and Review…"
        case .remove: "Remove Review"
        }
    }

    func systemImage(for review: Review?) -> String {
        switch self {
        case .start: review == nil ? "text.magnifyingglass" : "arrow.clockwise"
        case .startAgain: "arrow.clockwise"
        case .stop: "stop.fill"
        case .openSession: "terminal"
        case .draftReplies: "text.bubble"
        case .chooseFolder: "folder"
        case .remove: "trash"
        }
    }

    var shortcut: String? {
        switch self {
        case .start, .startAgain: "r"
        case .openSession: "t"
        case .draftReplies: "d"
        case .stop, .remove: "x"
        case .chooseFolder: nil
        }
    }
}

enum ReviewPalette {
    static func actions(
        selected: PullRequest?, review: Review?, terminal: TerminalApp, perform: @escaping (ReviewAction) -> Void
    ) -> [PaletteEntry] {
        guard let selected else { return [] }
        return ReviewAction.available(for: review).map { action in
            .action(
                "pull-requests/review-\(action)", title: action.title(for: review, in: terminal), detail: selected.reference,
                systemImage: action.systemImage(for: review), shortcut: action.shortcut
            ) { perform(action) }
        }
    }

    /// Reviews of pull requests that left the list, such as merged ones. Only
    /// here can they still be opened or removed.
    static func otherReviews(
        _ reviews: [Review], terminal: TerminalApp, draftReplies: @escaping (Review) -> Void, open: @escaping (Review) -> Void,
        remove: @escaping (Review) -> Void
    ) -> [PaletteEntry] {
        reviews.sorted { $0.startedAt > $1.startedAt }.flatMap { review in
            let detail = "\(review.target.repository)#\(review.target.number)"
            let draftEntry: [PaletteEntry] = review.status == .ready ? [
                .action("reviews/\(review.id)/draft-replies", title: "Draft Replies", detail: detail, systemImage: "text.bubble") { draftReplies(review) },
            ] : []
            let openEntry: [PaletteEntry] = review.canOpenSession ? [
                .action("reviews/\(review.id)/open", title: ReviewAction.openSession.title(for: review, in: terminal), detail: detail, systemImage: "terminal") { open(review) },
            ] : []
            return draftEntry + openEntry + [
                .action(
                    "reviews/\(review.id)/remove", title: review.isRunning ? "Stop Review" : "Remove Review", detail: detail,
                    systemImage: review.isRunning ? "stop.fill" : "trash"
                ) { remove(review) },
            ]
        }
    }
}
