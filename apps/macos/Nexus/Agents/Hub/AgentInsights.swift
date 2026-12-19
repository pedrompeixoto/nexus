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
        var tokens = 0
        var duration = 0.0
        /// What the line adds up, for one that folds.
        var parts: [Line] = []
        var id: String { label }
    }

    static let maxLines = 10
    static let mcp = "MCP"

    private(set) var stats = TelemetryStats()
    /// All MCP tools are one line, with a part for each server, and in that one for each of its tools.
    private(set) var tools: [Line] = []
    private(set) var models: [Line] = []
    private(set) var agents: [Line] = []
    /// Only of model calls that worked on a skill.
    private(set) var skills: [Line] = []
    private(set) var slowest: [TelemetryEvent] = []

    /// `name` gives a session or subagent its name by `AgentSession` key.
    init(_ events: some Sequence<TelemetryEvent>, name: (String) -> String?) {
        var tools: [String: Line] = [:]
        var mcpServers: [String: Line] = [:]
        var mcpTools: [String: [String: Line]] = [:]
        var models: [String: Line] = [:]
        var agents: [String: Line] = [:]
        var skills: [String: Line] = [:]
        var timed: [TelemetryEvent] = []
        for event in events {
            stats.add(event)
            switch event.kind {
            case .toolResult:
                if event.isMCPTool {
                    Self.count(event, as: Self.mcp, in: &tools)
                    Self.count(event, as: event.mcpTool?.server ?? "Unknown", in: &mcpServers)
                    if let tool = event.mcpTool { Self.count(event, as: tool.name, in: &mcpTools[tool.server, default: [:]]) }
                } else {
                    Self.count(event, as: event.tool ?? "Unknown", in: &tools)
                }
                timed.append(event)
            case .modelCall:
                let model = event.model ?? "Unknown"
                models[model, default: Line(label: model)].value += Double(event.inputTokens + event.outputTokens)
                models[model]?.cost += event.cost
                let session = name(event.sessionKey) ?? AgentSession.nickname(for: event.sessionID)
                let agent = event.agentID.map { name(AgentSession.key(event.source, $0)) ?? event.agentName ?? "Subagent" }
                let label = [session, agent].compactMap { $0 }.joined(separator: " › ")
                agents[label, default: Line(label: label)].value += event.cost
                if let skill = event.skill {
                    skills[skill, default: Line(label: skill)].value += event.cost
                    skills[skill]?.tokens += event.inputTokens + event.outputTokens
                }
                timed.append(event)
            default:
                break
            }
        }
        func sorted(_ lines: [String: Line]) -> [Line] {
            Array(lines.values.sorted { ($1.value, $0.label) < ($0.value, $1.label) }.prefix(Self.maxLines))
        }
        for (server, tools) in mcpTools { mcpServers[server]?.parts = sorted(tools) }
        tools[Self.mcp]?.parts = sorted(mcpServers)
        self.tools = sorted(tools)
        // It's the only way to its servers, so it stays even when ten tools are used more.
        if let mcp = tools[Self.mcp], !self.tools.contains(mcp) { self.tools[Self.maxLines - 1] = mcp }
        self.models = sorted(models)
        self.agents = sorted(agents)
        self.skills = sorted(skills)
        slowest = Array(timed.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }.prefix(Self.maxLines))
    }

    private static func count(_ event: TelemetryEvent, as label: String, in lines: inout [String: Line]) {
        lines[label, default: Line(label: label)].value += 1
        if event.failed { lines[label]?.failed += 1 }
        lines[label]?.duration += event.duration ?? 0
    }
}
