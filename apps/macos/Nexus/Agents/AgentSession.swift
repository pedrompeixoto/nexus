import Foundation

nonisolated struct IssueReference: Equatable, Sendable {
    let id: String

    /// Finds an ID such as PER-102 in a branch name. Linear's own branch
    /// names write it in lowercase, as in `feature/per-102-show-prs`.
    static func find(inBranch branch: String) -> IssueReference? {
        let pattern = /(?:^|[\/_.-])([A-Za-z]{2,7}-[0-9]{1,7})(?=$|[\/_.-])/
        guard let match = branch.firstMatch(of: pattern) else { return nil }
        return IssueReference(id: match.1.uppercased())
    }

    func url(workspace: String) -> URL? {
        guard !workspace.isEmpty else { return nil }
        return URL(string: "https://linear.app/\(workspace)/issue/\(id)")
    }
}

nonisolated struct AgentSession: Identifiable, Equatable, Sendable {
    let id: String
    var source: AgentSource
    var sessionID: String
    var parentID: String?
    var name: String?
    var agentType: String?
    var cwd: String?
    var branch: String?
    var status: AgentStatus
    var activity: String?
    var startedAt: Date
    var updatedAt: Date
    var endedAt: Date?
    var pid: Int32?

    static func key(_ source: AgentSource, _ id: String) -> String { "\(source.rawValue):\(id)" }

    var isSubagent: Bool { parentID != nil }
    var issue: IssueReference? { branch.flatMap(IssueReference.find(inBranch:)) }
    var folderName: String? { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } }

    var displayName: String {
        name ?? agentType ?? (isSubagent ? "Subagent" : folderName) ?? "Claude Code session"
    }

    var displayFolder: String? {
        guard let cwd else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        if cwd == trimmedHome { return "~" }
        if cwd.hasPrefix(trimmedHome + "/") { return "~" + cwd.dropFirst(trimmedHome.count) }
        return cwd
    }
}

nonisolated struct AgentRow: Identifiable, Equatable, Sendable {
    let session: AgentSession
    let isChild: Bool
    /// A subagent shows its folder and branch only where they differ from its session's.
    let showsFolder: Bool
    let showsBranch: Bool

    var id: String { session.id }
}
