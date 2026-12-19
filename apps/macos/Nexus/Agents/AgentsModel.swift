import Foundation
import Observation
import OSLog

@Observable
final class AgentsModel {
    static let endedLifetime: TimeInterval = 60 * 60
    static let housekeepingInterval: Duration = .seconds(30)
    nonisolated static let alertScheme = "nexus"

    private(set) var sessions: [String: AgentSession] = [:]
    private(set) var listenerError: String?
    var selection: String?
    /// Every event that's applied.
    @ObservationIgnored var onEvent: ((AgentEvent) -> Void)?
    /// Whether to alert when a session finishes its turn.
    @ObservationIgnored var alertsWhenFinished: (AgentSession) -> Bool = { _ in true }

    @ObservationIgnored private let alerts: any AlertDelivering
    @ObservationIgnored private let branches: any BranchReading
    @ObservationIgnored private let sessionList: (any AgentSessionListing)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var socket: AgentEventSocket?
    @ObservationIgnored private var branchLookups: Set<String> = []
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]
    /// The arrival of the newest socket event applied to each session.
    @ObservationIgnored private var latestArrival: [String: UInt64] = [:]
    /// Sessions whose turn ended while their subagents went on, so they aren't done yet.
    @ObservationIgnored private var waitingForSubagents: Set<String> = []
    private nonisolated static let log = Logger(subsystem: "com.pmpp.Nexus", category: "agents")

    init(
        alerts: any AlertDelivering,
        branches: any BranchReading = GitBranchReader(),
        sessionList: (any AgentSessionListing)? = ClaudeSessionDirectory.default,
        now: @escaping () -> Date = Date.init
    ) {
        self.alerts = alerts
        self.branches = branches
        self.sessionList = sessionList
        self.now = now
    }


    func startListening(at url: URL = AgentPaths.socket) {
        socket?.stop()
        let socket = AgentEventSocket(url: url) { [weak self] data, arrival in
            let event: AgentEvent?
            do {
                event = try AgentMessage.decode(data, receivedAt: Date())
            } catch {
                Self.log.debug("Dropped an agent message: \(String(describing: error))")
                return
            }
            guard let event else { return }
            Self.log.debug("Agent event \(String(describing: event.kind)) for \(event.source.rawValue):\(event.sessionID)")
            Task { @MainActor in self?.receive(event, arrival: arrival) }
        }
        do {
            try socket.start()
            self.socket = socket
            listenerError = nil
        } catch {
            self.socket = nil
            listenerError = error.message
        }
    }

    func stopListening() {
        socket?.stop()
        socket = nil
    }

    func run() async {
        seedFromSessionList()
        while !Task.isCancelled {
            housekeeping()
            try? await Task.sleep(for: Self.housekeepingInterval)
        }
    }


    /// `arrival` orders events from the socket: one that arrived before the
    /// session's newest applied event is out of date, so it changes nothing.
    func receive(_ event: AgentEvent, arrival: UInt64? = nil) {
        let key = AgentSession.key(event.source, event.sessionID)
        if let arrival {
            if let latest = latestArrival[key], arrival < latest { return }
            latestArrival[key] = arrival
        }
        let parentKey = event.parentID.map { AgentSession.key(event.source, $0) }
        if let parentKey, sessions[parentKey] == nil {
            sessions[parentKey] = AgentSession(
                id: parentKey, source: event.source, sessionID: event.parentID!, cwd: event.cwd,
                status: .working, startedAt: event.timestamp, updatedAt: event.timestamp
            )
            lookUpBranch(parentKey, in: event.cwd)
            lookUpName(parentKey)
        }

        let isNew = sessions[key] == nil
        var session = sessions[key] ?? AgentSession(
            id: key, source: event.source, sessionID: event.sessionID, parentID: parentKey,
            status: .idle, startedAt: event.timestamp, updatedAt: event.timestamp
        )
        // A session that ended comes back only when it's resumed; anything
        // else is a late event from before it ended.
        if session.status == .ended, ![.started, .promptSubmitted].contains(event.kind) { return }

        let previous = session.status
        let cwdChanged = event.cwd != nil && event.cwd != session.cwd
        session.status = event.kind.status(isSubagent: session.isSubagent)
        session.updatedAt = event.timestamp
        session.endedAt = session.status == .ended ? event.timestamp : nil
        if let name = event.name { session.name = name }
        if let agentType = event.agentType { session.agentType = agentType }
        if let cwd = event.cwd { session.cwd = cwd }
        let alreadySaid = event.isReminder && previous == .needsMe && session.activity != nil
        if let activity = event.activity, !alreadySaid { session.activity = activity }
        if let branch = event.branch { session.branch = branch }
        switch event.kind {
        case .promptSubmitted:
            session.turnStartedAt = event.timestamp
            session.finishedAt = nil
        case .turnEnded:
            // A reminder that the session is idle changes nothing.
            if previous != .idle { session.finishedAt = event.activity == nil ? event.timestamp : nil }
        case .started, .toolStarted, .toolFinished, .needsInput, .ended:
            session.finishedAt = nil
        }
        sessions[key] = session
        onEvent?(event)

        if session.status == .ended {
            endChildren(of: key, at: event.timestamp)
        }
        if session.status == .needsMe, previous != .needsMe || isNew {
            alert(session, title: "\(session.displayName) needs you", body: session.activity ?? "Waiting for you")
        }
        alertIfFinished(session, after: event, previous: previous)
        if event.branch == nil, isNew || cwdChanged || [.started, .promptSubmitted, .turnEnded].contains(event.kind) {
            lookUpBranch(key, in: session.cwd)
        }
        if session.name == nil, !session.isSubagent, isNew || [.started, .promptSubmitted, .turnEnded].contains(event.kind) {
            lookUpName(key)
        }
    }

    private func endChildren(of key: String, at time: Date) {
        for (childKey, child) in sessions where child.parentID == key && child.status != .ended {
            sessions[childKey]?.status = .ended
            sessions[childKey]?.endedAt = time
            sessions[childKey]?.updatedAt = time
        }
    }

    /// A turn that was interrupted or failed has an activity that says so, and
    /// doesn't count as finished.
    private func alertIfFinished(_ session: AgentSession, after event: AgentEvent, previous: AgentStatus) {
        guard event.kind == .turnEnded, event.activity == nil, !session.isSubagent else {
            waitingForSubagents.remove(session.id)
            return
        }
        guard previous != .idle || waitingForSubagents.contains(session.id) else { return }
        // Only this turn's: a subagent that never said it ended would block every later alert.
        let turnStart = session.turnStartedAt ?? session.startedAt
        let subagentsRun = sessions.values.contains {
            $0.parentID == session.id && $0.status != .ended && $0.updatedAt >= turnStart
        }
        if subagentsRun {
            waitingForSubagents.insert(session.id)
            return
        }
        waitingForSubagents.remove(session.id)
        guard alertsWhenFinished(session) else { return }
        let worked = session.turnStartedAt.map { "Worked for \(AgentFormat.duration(event.timestamp.timeIntervalSince($0))). " } ?? ""
        alert(session, title: "\(session.displayName) finished", body: worked + "Ready for your next prompt.")
    }

    /// One alert per session, so a new one replaces the one before it.
    private func alert(_ session: AgentSession, title: String, body: String) {
        let place = [session.folderName, session.branch].compactMap { $0 }.joined(separator: " · ")
        let alert = Alert(
            id: "agent-\(session.id)",
            title: title,
            subtitle: place,
            body: body,
            spokenText: title,
            url: Self.alertURL(for: session.id),
            group: "agents"
        )
        let alerts = alerts
        track { await alerts.deliver([alert]) }
    }

    static func alertURL(for key: String) -> URL {
        var components = URLComponents()
        components.scheme = alertScheme
        components.host = "agents"
        components.queryItems = [URLQueryItem(name: "session", value: key)]
        return components.url!
    }

    static func sessionKey(fromAlertURL url: URL) -> String? {
        guard url.scheme == alertScheme, url.host() == "agents" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value
    }

    private func lookUpBranch(_ key: String, in folder: String?) {
        guard let folder, !branchLookups.contains(key) else { return }
        branchLookups.insert(key)
        let branches = branches
        track { [weak self] in
            let branch = await branches.branch(in: folder)
            guard let self else { return }
            branchLookups.remove(key)
            guard sessions[key]?.cwd == folder else {
                // The agent changed folder meanwhile, so this branch is the old folder's.
                lookUpBranch(key, in: sessions[key]?.cwd)
                return
            }
            sessions[key]?.branch = branch
        }
    }

    private func lookUpName(_ key: String) {
        guard let sessionList, let sessionID = sessions[key]?.sessionID else { return }
        track { [weak self] in
            let entries = await Self.entries(of: sessionList)
            guard let self, let entry = entries.first(where: { $0.sessionId == sessionID }) else { return }
            sessions[key]?.pid = entry.pid
            if sessions[key]?.name == nil { sessions[key]?.name = AgentMessage.line(entry.name, limit: 100) }
        }
    }

    @concurrent
    private nonisolated static func entries(of list: any AgentSessionListing) async -> [ClaudeSessionDirectory.Entry] {
        list.entries()
    }


    func housekeeping() {
        markExitedSessionsEnded()
        prune()
    }

    func prune() {
        let cutoff = now().addingTimeInterval(-Self.endedLifetime)
        let expired = Set(sessions.values.filter { ($0.endedAt ?? .distantFuture) <= cutoff }.map(\.id))
        guard !expired.isEmpty else { return }
        sessions = sessions.filter { !expired.contains($0.key) && !expired.contains($0.value.parentID ?? "") }
        latestArrival = latestArrival.filter { sessions[$0.key] != nil }
        waitingForSubagents = waitingForSubagents.filter { sessions[$0] != nil }
        if let selection, sessions[selection] == nil {
            self.selection = nil
        }
    }

    /// A session that crashed or was killed never sends its end event, so
    /// check whether the process Claude Code listed for it is still running.
    private func markExitedSessionsEnded() {
        guard let sessionList else { return }
        let time = now()
        for session in sessions.values where session.status != .ended {
            guard let pid = session.pid, !sessionList.isRunning(pid) else { continue }
            sessions[session.id]?.status = .ended
            sessions[session.id]?.endedAt = time
            sessions[session.id]?.updatedAt = time
            endChildren(of: session.id, at: time)
        }
    }

    func seedFromSessionList() {
        guard let sessionList else { return }
        for entry in sessionList.entries() where sessionList.isRunning(entry.pid) {
            let key = AgentSession.key(.claudeCode, entry.sessionId)
            if let existing = sessions[key] {
                sessions[key]?.pid = entry.pid
                if existing.name == nil { sessions[key]?.name = AgentMessage.line(entry.name, limit: 100) }
                continue
            }
            let started = entry.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now()
            sessions[key] = AgentSession(
                id: key, source: .claudeCode, sessionID: entry.sessionId,
                name: AgentMessage.line(entry.name, limit: 100), cwd: AgentMessage.validPath(entry.cwd),
                status: entry.status == "busy" ? .working : .idle,
                startedAt: started, updatedAt: started, pid: entry.pid
            )
            lookUpBranch(key, in: sessions[key]?.cwd)
        }
    }


    var activeRows: [AgentRow] { rows(ended: false) }
    var endedRows: [AgentRow] { rows(ended: true) }
    var rows: [AgentRow] { activeRows + endedRows }

    var cards: [AgentCard] {
        let children = Dictionary(grouping: sessions.values.filter { $0.parentID != nil }, by: { $0.parentID! })
        return activeRows.filter { !$0.isChild }.map { row in
            AgentCard(session: row.session, children: children[row.id, default: []].sorted { Self.order($0.status, $0, $1.status, $1) })
        }
    }

    /// What ↑ and ↓ move through.
    var cardRows: [String] { cards.flatMap { [$0.id] + $0.subagents.map(\.id) } }

    /// Agents that wait for the user, longest first.
    var waiting: [AgentSession] {
        sessions.values.filter { $0.status == .needsMe }.sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }
    }

    var needsMeCount: Int { sessions.values.count(where: { $0.status == .needsMe }) }

    /// The session whose transcript shows while none is selected: of those at
    /// work, the one that the user asked last. The newest event only counts once
    /// nobody works, since it comes from another session all the time.
    func followedSession(in telemetry: [String: SessionTelemetry]) -> String? {
        let working = Set(cards.filter { $0.mood == .working || $0.mood == .needsMe }.map(\.id))
        func rank(_ key: String, _ usage: SessionTelemetry) -> (Int, Date, String) {
            guard working.contains(key) else { return (0, usage.lastEvent, key) }
            return (1, sessions[key]?.turnStartedAt ?? usage.turns.last?.start ?? .distantPast, key)
        }
        return telemetry.filter { sessions[$0.key] != nil && !$0.value.turns.isEmpty }
            .max { rank($0.key, $0.value) < rank($1.key, $1.value) }?.key
    }

    var selectedSession: AgentSession? { selection.flatMap { sessions[$0] } }

    private func rows(ended: Bool) -> [AgentRow] {
        let children = Dictionary(grouping: sessions.values.filter { $0.parentID != nil }, by: { $0.parentID! })
        let top = sessions.values.filter { $0.parentID == nil && ($0.status == .ended) == ended }
        func rank(_ session: AgentSession) -> AgentStatus {
            children[session.id, default: []].contains { $0.status == .needsMe } ? .needsMe : session.status
        }
        return top.sorted { Self.order(rank($0), $0, rank($1), $1) }.flatMap { session in
            let nested = children[session.id, default: []].sorted { Self.order($0.status, $0, $1.status, $1) }
            return [AgentRow(session: session, isChild: false, showsFolder: true, showsBranch: true)] + nested.map { child in
                AgentRow(
                    session: child, isChild: true,
                    showsFolder: child.cwd != session.cwd,
                    showsBranch: child.branch != session.branch
                )
            }
        }
    }

    private static func order(_ lhsRank: AgentStatus, _ lhs: AgentSession, _ rhsRank: AgentStatus, _ rhs: AgentSession) -> Bool {
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        if lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
        return lhs.id < rhs.id
    }


    func moveSelection(by offset: Int) {
        let rows = cardRows
        guard !rows.isEmpty else { return }
        guard let index = rows.firstIndex(where: { $0 == selection }) else {
            selection = offset >= 0 ? rows.first : rows.last
            return
        }
        selection = rows[min(max(index + offset, 0), rows.count - 1)]
    }

    func selectFirst() { selection = cardRows.first }
    func selectLast() { selection = cardRows.last }


    private func track(_ work: @escaping () async -> Void) {
        let id = UUID()
        pending[id] = Task {
            await work()
            pending[id] = nil
        }
    }

    func settle() async {
        while let task = pending.values.first {
            await task.value
        }
    }
}
