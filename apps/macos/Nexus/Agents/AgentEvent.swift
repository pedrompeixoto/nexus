import Foundation

nonisolated enum AgentSource: String, Sendable, CaseIterable {
    case claudeCode = "claude-code"
}

/// Cases are in sort order: an agent that needs the user comes first.
nonisolated enum AgentStatus: Int, Comparable, Sendable, CaseIterable {
    case needsMe, working, idle, ended

    var title: String {
        switch self {
        case .needsMe: "Needs me"
        case .working: "Working"
        case .idle: "Idle"
        case .ended: "Ended"
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What every agent CLI's events are mapped into, so the Agents view doesn't
/// depend on any one CLI. `sessionID` is the agent's own ID; a subagent also
/// has its session's ID as `parentID`.
nonisolated struct AgentEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case started, promptSubmitted, toolStarted, toolFinished, needsInput, turnEnded, ended
    }

    var source: AgentSource
    var sessionID: String
    var parentID: String?
    var kind: Kind
    var cwd: String?
    var branch: String?
    /// Nil leaves the agent's last activity in place.
    var activity: String?
    /// Says only that the agent still waits, less than the request before it did.
    var isReminder = false
    var name: String?
    var agentType: String?
    var timestamp: Date
}

nonisolated extension AgentEvent.Kind {
    func status(isSubagent: Bool) -> AgentStatus {
        switch self {
        // A new session waits for its first prompt; a new subagent starts on its task at once.
        case .started: isSubagent ? .working : .idle
        case .promptSubmitted, .toolStarted, .toolFinished: .working
        case .needsInput: .needsMe
        case .turnEnded: .idle
        case .ended: .ended
        }
    }
}
