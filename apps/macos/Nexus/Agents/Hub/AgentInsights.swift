import Foundation

/// What a list of events adds up to.
nonisolated struct AgentInsights: Equatable, Sendable {
    struct Line: Identifiable, Equatable, Sendable {
        var label: String
        /// What the bar's length shows.
        var value = 0.0
        /// The part of `value` that failed.
        var failed = 0.0
        var cost = 0.0
        var duration = 0.0
        var id: String { label }
    }

    static let maxLines = 10

    private(set) var stats = TelemetryStats()
    private(set) var tools: [Line] = []
    private(set) var models: [Line] = []
    private(set) var agents: [Line] = []
    private(set) var slowest: [TelemetryEvent] = []

    /// `name` gives a session or subagent its name by `AgentSession` key.
    init(_ events: some Sequence<TelemetryEvent>, name: (String) -> String?) {
        var tools: [String: Line] = [:]
        var models: [String: Line] = [:]
        var agents: [String: Line] = [:]
        var timed: [TelemetryEvent] = []
        for event in events {
            stats.add(event)
            switch event.kind {
            case .toolResult:
                let tool = event.tool ?? "Unknown"
                tools[tool, default: Line(label: tool)].value += 1
                if event.failed { tools[tool]?.failed += 1 }
                tools[tool]?.duration += event.duration ?? 0
                timed.append(event)
            case .modelCall:
                let model = event.model ?? "Unknown"
                models[model, default: Line(label: model)].value += Double(event.inputTokens + event.outputTokens)
                models[model]?.cost += event.cost
                let session = name(event.sessionKey) ?? AgentSession.nickname(for: event.sessionID)
                let agent = event.agentID.map { name(AgentSession.key(event.source, $0)) ?? event.agentName ?? "Subagent" }
                let label = [session, agent].compactMap { $0 }.joined(separator: " › ")
                agents[label, default: Line(label: label)].value += event.cost
                timed.append(event)
            default:
                break
            }
        }
        func sorted(_ lines: [String: Line]) -> [Line] {
            Array(lines.values.sorted { ($1.value, $0.label) < ($0.value, $1.label) }.prefix(Self.maxLines))
        }
        self.tools = sorted(tools)
        self.models = sorted(models)
        self.agents = sorted(agents)
        slowest = Array(timed.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }.prefix(Self.maxLines))
    }
}
