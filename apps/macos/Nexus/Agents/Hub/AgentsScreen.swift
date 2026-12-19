import Foundation
import Observation

enum AgentsPage: Int, CaseIterable, Identifiable {
    case room = 1, transcript, events, insights

    var id: Self { self }
    var shortcut: String { String(rawValue) }

    var title: String {
        switch self {
        case .room: "Room"
        case .transcript: "Transcript"
        case .events: "Raw events"
        case .insights: "Insights"
        }
    }

    var systemImage: String {
        switch self {
        case .room: "cat"
        case .transcript: "text.bubble"
        case .events: "list.bullet.rectangle"
        case .insights: "chart.bar"
        }
    }
}

/// What the Agents screen shows. It outlives the view, so switching away and
/// back keeps the page and the filters.
@Observable
final class AgentsScreen {
    var page: AgentsPage
    var search = ""
    var hiddenGroups: Set<TelemetryGroup> = []
    var inspected: TelemetryEvent?
    /// Whether Insights breaks MCP down by server and tool.
    var showsMCP = false

    static let mcpShortcut = "m"

    init(page: AgentsPage = .room) { self.page = page }

    /// From another page, it always ends up showing them.
    func toggleMCP() {
        showsMCP = page != .insights || !showsMCP
        page = .insights
    }
}

/// The events of one session or subagent, or of all of them.
nonisolated struct AgentFilter: Equatable, Sendable {
    /// The `AgentSession` key of the session.
    var session: String?
    /// The key of a subagent in it.
    var subagent: String?

    static let all = AgentFilter()

    init() {}

    init(_ selected: AgentSession?) {
        session = selected?.parentID ?? selected?.id
        subagent = selected?.isSubagent == true ? selected?.id : nil
    }

    func includes(_ event: TelemetryEvent) -> Bool {
        guard let session else { return true }
        guard event.sessionKey == session else { return false }
        guard let subagent else { return true }
        return event.agentID.map { AgentSession.key(event.source, $0) } == subagent
    }
}

nonisolated enum TelemetryGroup: String, CaseIterable, Identifiable, Sendable {
    case chat, model, tools, agents, alerts, other

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var systemImage: String {
        switch self {
        case .chat: "text.bubble"
        case .model: "sparkles"
        case .tools: "wrench.and.screwdriver"
        case .agents: "arrow.turn.down.right"
        case .alerts: "exclamationmark.triangle"
        case .other: "circle.dotted"
        }
    }
}

nonisolated extension TelemetryEvent {
    var group: TelemetryGroup {
        switch kind {
        case .prompt, .reply: .chat
        case .modelCall: .model
        case .toolDecision, .toolResult: .tools
        case .subagentFinished: .agents
        case .modelError, .needsInput: .alerts
        case .other: .other
        }
    }

    /// What happened, in a few words.
    var title: String {
        switch kind {
        case .prompt: isTaskNotice ? "Background task" : "Prompt"
        case .reply: "Reply"
        case .modelCall: model ?? "Model call"
        case .modelError: "API error" + (text("status_code").map { " \($0)" } ?? "")
        case .toolDecision: "\(tool ?? "Tool") \(text("decision") == "reject" ? "rejected" : "allowed")"
        case .toolResult: tool ?? "Tool"
        case .subagentFinished: "\(agentName ?? "Subagent") finished"
        case .needsInput: "Needs you"
        case .other: name
        }
    }

    /// The details that fit on one line.
    var summary: String {
        var parts: [String?] = []
        switch kind {
        case .prompt, .reply:
            parts = [message.flatMap { AgentMessage.line($0) } ?? "Text not included"]
        case .modelCall:
            parts = [
                "\(AgentFormat.tokens(inputTokens)) in", "\(AgentFormat.tokens(outputTokens)) out",
                cachedTokens > 0 ? "\(AgentFormat.tokens(cachedTokens)) cached" : nil, AgentFormat.cost(cost),
            ]
        case .modelError:
            parts = [model, AgentMessage.line(text("error"))]
        case .toolDecision:
            parts = [toolDetail, text("source")]
        case .toolResult:
            parts = [toolDetail, failed ? "failed" : nil, failed ? AgentMessage.line(text("error")) : nil]
        case .subagentFinished:
            parts = [number("total_tokens").map { "\(AgentFormat.tokens(Int(min(max($0, 0), 1e12)))) tokens" }]
        case .needsInput:
            parts = [text("activity")]
        case .other:
            parts = attributes.filter { !Self.isBackground($0.key) }.sorted { $0.key < $1.key }.prefix(3)
                .map { "\($0.key)=\(AgentMessage.line($0.value.text, limit: 40) ?? "")" }
        }
        return (parts + [duration.map(AgentFormat.duration)]).compactMap { $0 }.joined(separator: " · ")
    }

    /// Attributes that every event has, which say nothing about this one.
    static func isBackground(_ key: String) -> Bool {
        ["anthropic.", "event.", "session.", "terminal.", "prompt.id", "message.uuid", "agent_id"].contains { key.hasPrefix($0) }
    }

    /// Whether the search finds it by its name, its session's or any attribute.
    func matches(_ search: String, sessionName: String?) -> Bool {
        let words = search.split(separator: " ")
        guard !words.isEmpty else { return true }
        let texts = [name, title, sessionName ?? ""] + attributes.flatMap { [$0.key, $0.value.text] }
        return words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }
}
