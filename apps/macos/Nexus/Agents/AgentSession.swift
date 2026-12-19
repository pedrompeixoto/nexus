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

nonisolated extension String {
    /// The same in every launch, unlike `hashValue` (FNV-1a).
    var stableHash: UInt64 {
        utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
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
    /// When the user's last prompt started its turn.
    var turnStartedAt: Date?
    /// When the last turn finished by itself. Nil once another starts, and
    /// after a turn that was interrupted or failed.
    var finishedAt: Date?
    var pid: Int32?

    static func key(_ source: AgentSource, _ id: String) -> String { "\(source.rawValue):\(id)" }

    var isSubagent: Bool { parentID != nil }
    var issue: IssueReference? { branch.flatMap(IssueReference.find(inBranch:)) }
    var folderName: String? { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } }

    var displayName: String {
        name ?? agentType ?? (isSubagent ? "Subagent" : Self.nickname(for: sessionID))
    }

    /// Such as "brave-otter": the same for a session every time, and easier
    /// to tell apart than IDs.
    static func nickname(for id: String) -> String {
        let hash = id.stableHash
        let adjectives = ["brave", "sleepy", "quick", "calm", "witty", "bold", "sunny", "lucky", "zesty", "fuzzy",
                          "swift", "jolly", "mellow", "nimble", "plucky", "cosmic", "gentle", "clever", "merry", "snappy"]
        let animals = ["otter", "fox", "heron", "panda", "lynx", "koala", "badger", "falcon", "gecko", "moose",
                       "orca", "yak", "wombat", "raven", "bison", "marten", "puffin", "lemur", "ibex", "newt"]
        return "\(adjectives[Int(hash % 20)])-\(animals[Int(hash / 20 % 20)])"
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

/// A session with its subagents, as one card shows them.
nonisolated struct AgentCard: Identifiable, Equatable, Sendable {
    /// Finished subagents listed, so a long session's card stays short.
    static let maxFinished = 3

    let session: AgentSession
    let subagents: [AgentSession]
    let hiddenSubagents: Int

    var id: String { session.id }

    init(session: AgentSession, children: [AgentSession]) {
        self.session = session
        let running = children.filter { $0.status != .ended }
        let finished = children.filter { $0.status == .ended }.sorted { $0.updatedAt > $1.updatedAt }
        subagents = running + finished.prefix(Self.maxFinished)
        hiddenSubagents = max(0, finished.count - Self.maxFinished)
    }

    var mood: AgentMood {
        let all = [session] + subagents
        if all.contains(where: { $0.status == .needsMe }) { return .needsMe }
        if all.contains(where: { $0.status == .working }) { return .working }
        return session.mood
    }
}

/// What an agent's cat and card show.
nonisolated enum AgentMood: Equatable, Sendable {
    case needsMe, working, finished, idle
}

nonisolated extension AgentSession {
    var mood: AgentMood {
        switch status {
        case .needsMe: .needsMe
        case .working: .working
        case .idle: finishedAt == nil ? .idle : .finished
        case .ended: .finished
        }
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
