import Foundation

nonisolated enum TelemetryValue: Equatable, Sendable {
    case text(String)
    case number(Double)
    case bool(Bool)

    var text: String {
        switch self {
        case let .text(text): text
        case let .number(number): number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        case let .bool(bool): String(bool)
        }
    }

    /// Claude Code sends some numbers and flags as text.
    var number: Double? {
        switch self {
        case let .text(text): Double(text).flatMap { $0.isFinite ? $0 : nil }
        case let .number(number): number
        case .bool: nil
        }
    }

    var bool: Bool? {
        switch self {
        case let .text(text): Bool(text)
        case .number: nil
        case let .bool(bool): bool
        }
    }
}

/// One log event from an agent CLI's telemetry, such as a model call or a
/// tool's result.
nonisolated struct TelemetryEvent: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case prompt, reply, modelCall, modelError, toolDecision, toolResult, subagentFinished, needsInput, other
    }

    /// Given by the model, in the order events arrive.
    var id = 0
    var source: AgentSource
    /// Without the CLI's prefix, such as `api_request`.
    var name: String
    var time: Date
    var sessionID: String
    /// Nil for the session's main agent.
    var agentID: String?
    var attributes: [String: TelemetryValue]
    /// Set by the model, so that each key of a search doesn't make it again.
    var searchText: [UInt8]?

    var kind: Kind {
        switch name {
        case "user_prompt": .prompt
        case "assistant_response": .reply
        case "api_request": .modelCall
        case "api_error": .modelError
        case "tool_decision": .toolDecision
        case "tool_result": .toolResult
        case "subagent_completed": .subagentFinished
        case "needs_input": .needsInput
        default: .other
        }
    }

    var sessionKey: String { AgentSession.key(source, sessionID) }

    func text(_ key: String) -> String? { attributes[key]?.text }
    func number(_ key: String) -> Double? { attributes[key]?.number }

    var promptID: String? { text("prompt.id") }
    var model: String? { text("model") }
    /// The skill a model call worked on. A subagent that a skill started has it too.
    var skill: String? { text("skill.name").flatMap { $0.isEmpty ? nil : $0 } }
    /// An MCP tool has its server's name too, such as `linear › get_issue`.
    var tool: String? { mcpTool.map { "\($0.server) › \($0.name)" } ?? text("tool_name") }

    /// Claude Code calls every tool of a server that the user added `mcp_tool`.
    var isMCPTool: Bool {
        guard let name = text("tool_name") else { return false }
        return name == "mcp_tool" || name.hasPrefix("mcp__")
    }

    /// Nil when Claude Code leaves the names out, as it does by default.
    var mcpTool: (server: String, name: String)? {
        guard isMCPTool else { return nil }
        if let json = text("tool_parameters"),
           let names = try? JSONDecoder().decode(MCPNames.self, from: Data(json.utf8)) {
            return (names.server, names.tool)
        }
        let parts = text("tool_name")?.components(separatedBy: "__") ?? []
        return parts.count >= 3 ? (parts[1], parts[2...].joined(separator: "__")) : nil
    }

    private struct MCPNames: Decodable {
        var server: String
        var tool: String

        enum CodingKeys: String, CodingKey {
            case server = "mcp_server_name", tool = "mcp_tool_name"
        }
    }

    var duration: TimeInterval? { number("duration_ms").map { $0 / 1000 } }
    var cost: Double { max(0, number("cost_usd") ?? 0) }
    var failed: Bool { kind == .modelError || (kind == .toolResult && attributes["success"]?.bool == false) }

    var agentName: String? {
        if let name = text("agent.name") ?? text("agent_type") { return name }
        guard let source = text("query_source"), source.hasPrefix("agent:") else { return nil }
        return source.split(separator: ":").last.map(String.init)
    }

    var inputTokens: Int { tokens("input_tokens") + tokens("cache_read_tokens") + tokens("cache_creation_tokens") }
    var cachedTokens: Int { tokens("cache_read_tokens") }
    var outputTokens: Int { tokens("output_tokens") }

    private func tokens(_ key: String) -> Int {
        Int(min(max(number(key) ?? 0, 0), 1e12))
    }

    /// The prompt or reply. Nil when Claude Code leaves it out, as it does by default.
    var message: String? {
        let text = kind == .prompt ? text("prompt") : text("response")
        return text.flatMap { $0.isEmpty || $0 == "<REDACTED>" ? nil : $0 }
    }

    /// Claude Code tells the agent about its background tasks in a prompt that the user didn't write.
    var isTaskNotice: Bool {
        kind == .prompt && (message?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<task-notification>") ?? false)
    }

    /// What the tool worked on, such as its command or file.
    var toolDetail: String? {
        for key in ["tool_input", "tool_parameters"] {
            guard let json = text(key),
                  let input = try? JSONDecoder().decode(ClaudeCodeAdapter.ToolInput.self, from: Data(json.utf8)),
                  let detail = input.detail ?? input.subagentType
            else { continue }
            return AgentMessage.line(detail)
        }
        return nil
    }
}

/// Adds up what a session, an agent or a turn used.
nonisolated struct TelemetryStats: Equatable, Sendable {
    var events = 0
    var prompts = 0
    var modelCalls = 0
    var modelErrors = 0
    var inputTokens = 0
    var cachedTokens = 0
    var outputTokens = 0
    var cost = 0.0
    var toolCalls = 0
    var toolFailures = 0

    var tokens: Int { inputTokens + outputTokens }

    mutating func add(_ event: TelemetryEvent) {
        events += 1
        switch event.kind {
        case .prompt:
            if !event.isTaskNotice { prompts += 1 }
        case .modelCall:
            modelCalls += 1
            inputTokens += event.inputTokens
            cachedTokens += event.cachedTokens
            outputTokens += event.outputTokens
            cost += event.cost
        case .modelError:
            modelErrors += 1
        case .toolResult:
            toolCalls += 1
            if event.failed { toolFailures += 1 }
        default:
            break
        }
    }
}
