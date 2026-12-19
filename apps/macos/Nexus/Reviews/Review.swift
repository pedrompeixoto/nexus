import Foundation

/// A local review of one pull request, kept between launches.
nonisolated struct Review: Identifiable, Equatable, Codable, Sendable {
    enum Status: Equatable, Codable, Sendable {
        /// Finding the clone, fetching the pull request and making the worktree.
        case preparing
        /// From when the terminal was asked to open the session until the replies are drafted.
        case reviewing
        case ready
        case failed(ReviewProblem)
    }

    /// One for each run, so a new run never reuses the folder of a stopped one.
    let runID: UUID
    /// The pull request's ID.
    let id: String
    var target: ReviewTarget
    var status: Status
    var startedAt: Date
    var finishedAt: Date?
    /// The top folder of the user's clone.
    var root: String?
    /// Set once the worktree exists.
    var worktree: String?
    /// Set once the terminal was asked to open the session.
    var sessionID: String?
    /// When the terminal was asked to open the session. Nil again once the session ended.
    var openedAt: Date?
    /// Where the session was opened last. Nil for a review from before they ran in one.
    var terminal: TerminalApp?
    /// `claude` itself, while it runs.
    var process: ProcessIdentity?
    /// The session asked something, such as whether it may run a command.
    var needsUser: Bool?
    var skill: String?
    /// Nil until it's ready, and for one that was ready before Nexus kept them.
    var findings: [ReviewFinding]?

    var isRunning: Bool { status == .preparing || status == .reviewing }
    var canOpenSession: Bool { sessionID != nil && worktree != nil && status != .preparing }
    /// The terminal the session is in now.
    var openTerminal: TerminalApp? { openedAt == nil ? nil : terminal }

    var problem: ReviewProblem? {
        if case let .failed(problem) = status { problem } else { nil }
    }

    /// What to offer first for its problem.
    var fix: ReviewProblem.Fix? {
        guard let problem else { return nil }
        if problem == .sessionEnded, canOpenSession { return .openSession }
        return problem.fix == .openSession && !canOpenSession ? .retry : problem.fix
    }
}

/// What an agent does on this Mac for a pull request.
nonisolated enum AgentJob: Sendable {
    case review, babysitter
}

/// Why a local agent couldn't start or finish.
nonisolated enum ReviewProblem: Equatable, Codable, Sendable {
    case claudeMissing
    /// The remembered folder is gone.
    case folderMissing(path: String)
    case notARepository(path: String)
    /// The folder is a clone, but of something else.
    case notAClone(path: String)
    case fetchFailed(String)
    case worktreeFailed(String)
    case couldNotStart(String)
    case agentFailed(status: Int32, detail: String?)
    case interrupted
    /// The session ended in its terminal before the review was done, or the babysitter with it.
    case sessionEnded

    enum Fix: Equatable, Sendable {
        case chooseFolder, installClaude, openSession, retry
    }

    static let installCommand = "curl -fsSL https://claude.ai/install.sh | bash"
    static let installURL = URL(string: "https://code.claude.com/docs/en/setup")!

    func title(for job: AgentJob = .review) -> String {
        switch self {
        case .claudeMissing: "Claude Code isn't installed"
        case .folderMissing: "The repo's folder is gone"
        case .notARepository: "That folder isn't a Git repo"
        case .notAClone: "That folder is a different repo"
        case .fetchFailed: "Couldn't fetch the pull request"
        case .worktreeFailed: "Couldn't make the \(job == .review ? "review" : "babysitter")'s worktree"
        case .couldNotStart: "Couldn't start Claude Code"
        case .agentFailed: "The review failed"
        case .interrupted: job == .review ? "The review stopped when Nexus quit" : "Nexus quit before the babysitter started"
        case .sessionEnded: "The \(job == .review ? "review" : "babysitter")'s session was closed"
        }
    }

    func message(repository: String, for job: AgentJob = .review) -> String {
        switch self {
        case .claudeMissing:
            "Nexus \(job == .review ? "reviews" : "babysits") with Claude Code, but couldn't find claude on your PATH or in ~/.local/bin. Install it with this command in Terminal, then \(job == .review ? "review" : "babysit") again."
        case let .folderMissing(path):
            "Nexus remembered \(path) as your clone of \(repository), but it isn't there anymore. Choose where it is now."
        case let .notARepository(path):
            "\(path) isn't in a Git repo. Choose your local clone of \(repository)."
        case let .notAClone(path):
            "None of the remotes of \(path) is \(repository) on GitHub. Choose your local clone of \(repository)."
        case let .fetchFailed(detail):
            "git fetch failed: \(detail) Check that you can fetch from GitHub in Terminal, then retry."
        case let .worktreeFailed(detail):
            "git worktree add failed: \(detail)"
        case let .couldNotStart(detail):
            detail
        case let .agentFailed(status, detail):
            [detail, "claude exited with status \(status). Open the session to see what happened."]
                .compactMap { $0 }.joined(separator: " ")
        case .interrupted:
            job == .review ? "Retry to review again, or open the session to pick up where it stopped." : "Babysit again to start it."
        case .sessionEnded:
            job == .review
                ? "It ended before the review was done. Open it to go on where it stopped, or retry to start over."
                : "Nobody is watching the pull request now. Babysit again to go on where it stopped."
        }
    }

    /// What to offer first, as the notice's main button.
    var fix: Fix {
        switch self {
        case .claudeMissing: .installClaude
        case .folderMissing, .notARepository, .notAClone: .chooseFolder
        case .agentFailed, .interrupted: .openSession
        case .fetchFailed, .worktreeFailed, .couldNotStart, .sessionEnded: .retry
        }
    }
}
