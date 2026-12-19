import Foundation
import Observation

/// Everything from one of the user's prompts to the next.
nonisolated struct AgentTurn: Identifiable, Equatable, Sendable {
    static let maxSteps = 300

    let id: Int
    var start: Date
    var end: Date
    var prompt: TelemetryEvent?
    /// The main agent's answers. A background task that finishes can bring another.
    var replies: [TelemetryEvent] = []
    /// Model calls, tools and subagents, oldest first.
    var steps: [TelemetryEvent] = []
    var stats = TelemetryStats()

    mutating func add(_ event: TelemetryEvent) {
        stats.add(event)
        start = min(start, event.time)
        end = max(end, event.time)
        switch event.kind {
        case .prompt:
            if prompt == nil, !event.isTaskNotice { prompt = event }
        case .reply where event.agentID == nil:
            replies.append(event)
        case .modelCall, .modelError, .toolResult, .subagentFinished, .needsInput:
            // Batches can overlap, so an event can arrive after a later one.
            let index = steps.lastIndex { $0.time <= event.time }.map { $0 + 1 } ?? 0
            steps.insert(event, at: index)
            if steps.count > Self.maxSteps { steps.removeFirst() }
        default:
            break
        }
    }
}

nonisolated struct SessionTelemetry: Equatable, Sendable {
    struct Context: Equatable, Sendable {
        var tokens: Int
        var window: Int
        var time: Date
        var fraction: Double { min(1, Double(tokens) / Double(window)) }
    }

    static let maxTurns = 200

    var terminal: String?
    var stats = TelemetryStats()
    /// By `AgentSession` key, the session's own for its main agent.
    var agents: [String: TelemetryStats] = [:]
    var agentNames: [String: String] = [:]
    var turns: [AgentTurn] = []
    /// How full the main agent's context was at its last model call.
    var context: Context?
    var lastEvent = Date.distantPast
    fileprivate var turnOfPrompt: [String: Int] = [:]
    fileprivate var nextTurn = 0

    fileprivate mutating func add(_ event: TelemetryEvent) {
        stats.add(event)
        let agent = event.agentID.map { AgentSession.key(event.source, $0) } ?? event.sessionKey
        agents[agent, default: TelemetryStats()].add(event)
        if event.agentID != nil, let name = event.agentName { agentNames[agent] = name }
        if terminal == nil { terminal = event.text("terminal.type") }
        lastEvent = max(lastEvent, event.time)
        if event.kind == .modelCall, event.agentID == nil, event.time >= context?.time ?? .distantPast,
           let window = event.number("context_window_size"), window > 0 {
            context = Context(tokens: event.inputTokens, window: Int(min(window, 1e12)), time: event.time)
        }
        if let index = turn(for: event) { turns[index].add(event) }
    }

    /// Nil for what happens outside a turn, such as plugins that load at launch.
    private mutating func turn(for event: TelemetryEvent) -> Int? {
        if let id = event.promptID, let turn = turnOfPrompt[id] {
            return turns.lastIndex { $0.id == turn }
        }
        if event.kind == .other || event.kind == .toolDecision { return nil }
        let startsTurn = event.kind == .prompt ? !event.isTaskNotice : event.promptID != nil
        // A notice about a background task belongs to the turn that started the task.
        if !startsTurn, let last = turns.last {
            if let id = event.promptID { turnOfPrompt[id] = last.id }
            return turns.count - 1
        }
        nextTurn += 1
        turns.append(AgentTurn(id: nextTurn, start: event.time, end: event.time))
        if let id = event.promptID { turnOfPrompt[id] = nextTurn }
        if turns.count > Self.maxTurns {
            let dropped = turns.removeFirst().id
            turnOfPrompt = turnOfPrompt.filter { $0.value != dropped }
        }
        return turns.count - 1
    }
}

/// What agents' telemetry says they did and used. Kept in memory only, so
/// prompts and replies are never written to disk.
@Observable
final class AgentTelemetry {
    static let maxEvents = 5000
    static let maxSessions = 100
    static let minutes = 30

    /// Every event, oldest first.
    private(set) var events: [TelemetryEvent] = []
    private(set) var sessions: [String: SessionTelemetry] = [:]
    private(set) var totals = TelemetryStats()
    private(set) var receiverError: String?
    @ObservationIgnored private var receiver: TelemetryReceiver?
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var seen: Set<String> = []

    func startReceiving(port: UInt16 = TelemetryReceiver.defaultPort) async {
        receiver?.stop()
        let receiver = TelemetryReceiver(port: port) { [weak self] events in
            Task { @MainActor in self?.receive(events) }
        }
        self.receiver = receiver
        do {
            try await receiver.start()
            receiverError = nil
        } catch {
            if self.receiver === receiver { self.receiver = nil }
            receiverError = error.message
        }
    }

    func stopReceiving() {
        receiver?.stop()
        receiver = nil
    }

    func receive(_ batch: [TelemetryEvent]) {
        for var event in batch {
            // An exporter sends a batch again if it missed the answer.
            if let key = Self.deliveryKey(event), !seen.insert(key).inserted { continue }
            nextID += 1
            event.id = nextID
            events.append(event)
            totals.add(event)
            sessions[event.sessionKey, default: SessionTelemetry()].add(event)
        }
        // Dropped in bulk, since taking one off the front moves all the others.
        if events.count > Self.maxEvents + Self.maxEvents / 10 {
            let dropped = events.count - Self.maxEvents
            events.prefix(dropped).compactMap(Self.deliveryKey).forEach { seen.remove($0) }
            events.removeFirst(dropped)
        }
        if sessions.count > Self.maxSessions {
            let oldest = sessions.sorted { $0.value.lastEvent < $1.value.lastEvent }.prefix(sessions.count - Self.maxSessions)
            oldest.forEach { sessions[$0.key] = nil }
        }
    }

    /// Hooks say an agent waits for the user while it waits. Telemetry only
    /// says so after the answer.
    func receive(_ event: AgentEvent) {
        guard event.kind == .needsInput, !event.isReminder else { return }
        var attributes: [String: TelemetryValue] = [:]
        if let activity = event.activity { attributes["activity"] = .text(activity) }
        if let type = event.agentType { attributes["agent_type"] = .text(type) }
        receive([TelemetryEvent(
            source: event.source, name: "needs_input", time: event.timestamp,
            sessionID: event.parentID ?? event.sessionID, agentID: event.parentID == nil ? nil : event.sessionID,
            attributes: attributes
        )])
    }

    func clear() {
        events = []
        sessions = [:]
        totals = TelemetryStats()
        seen = []
    }

    /// Events in each of the last `minutes` minutes, the current one last.
    func activity(at now: Date) -> [Int] {
        var counts = Array(repeating: 0, count: Self.minutes)
        for event in events.reversed() {
            let age = Int(max(0, now.timeIntervalSince(event.time)) / 60)
            if age >= Self.minutes { break }
            counts[Self.minutes - 1 - age] += 1
        }
        return counts
    }

    private static func deliveryKey(_ event: TelemetryEvent) -> String? {
        guard let sequence = event.text("event.sequence") else { return nil }
        return "\(event.sessionID) \(sequence) \(event.time.timeIntervalSince1970)"
    }
}
