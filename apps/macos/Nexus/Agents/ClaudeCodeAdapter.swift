import Foundation

/// Maps Claude Code hook payloads (https://code.claude.com/docs/en/hooks)
/// into `AgentEvent`s.
nonisolated enum ClaudeCodeAdapter {
    /// The hook events Nexus adds to Claude Code's settings.
    static let hookEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "Notification", "Stop", "StopFailure", "Interrupt",
        "SubagentStart", "SubagentStop", "SessionEnd",
    ]

    static let needsInputNotifications: Set = [
        "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
    ]

    struct InvalidPayload: Error {}

    static func event(from data: Data, at timestamp: Date) throws -> AgentEvent? {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let sessionID = payload.sessionID, AgentMessage.isValidID(sessionID),
              let hookEvent = payload.hookEventName
        else { throw InvalidPayload() }
        let agentID = payload.agentID.flatMap { AgentMessage.isValidID($0) ? $0 : nil }
        guard let (kind, activity) = kindAndActivity(hookEvent, payload) else { return nil }
        return AgentEvent(
            source: .claudeCode,
            sessionID: agentID ?? sessionID,
            parentID: agentID == nil ? nil : sessionID,
            kind: kind,
            cwd: AgentMessage.validPath(payload.cwd),
            activity: AgentMessage.line(activity),
            name: AgentMessage.line(payload.sessionTitle, limit: 100),
            agentType: AgentMessage.line(payload.agentType, limit: 100),
            timestamp: timestamp
        )
    }

    private static func kindAndActivity(_ hookEvent: String, _ payload: Payload) -> (AgentEvent.Kind, String?)? {
        let tool = payload.toolName ?? "a tool"
        switch hookEvent {
        case "SessionStart", "SubagentStart":
            return (.started, nil)
        case "UserPromptSubmit":
            return (.promptSubmitted, "Thinking")
        case "PreToolUse" where tool == "AskUserQuestion":
            return (.needsInput, "Asking you a question")
        case "PreToolUse":
            return (.toolStarted, activity(tool: tool, input: payload.toolInput))
        case "PostToolUse" where tool == "AskUserQuestion", "PostToolUseFailure" where tool == "AskUserQuestion":
            return (.toolFinished, "Got your answer")
        case "PostToolUse", "PostToolUseFailure":
            return (.toolFinished, activity(tool: tool, input: payload.toolInput))
        case "PermissionRequest":
            let detail = payload.toolInput.flatMap(\.detail).flatMap { AgentMessage.line($0) }
            return (.needsInput, "Asking to use \(tool)" + (detail.map { ": \($0)" } ?? ""))
        case "Notification":
            guard let type = payload.notificationType else { return nil }
            if needsInputNotifications.contains(type) {
                return (.needsInput, payload.message ?? "Waiting for you")
            }
            // Claude Code sends this after a turn has ended and the prompt sat unanswered for a while.
            if type == "idle_prompt" { return (.turnEnded, nil) }
            return nil
        case "Stop":
            return (.turnEnded, nil)
        case "StopFailure":
            return (.turnEnded, "Stopped: \(payload.error ?? "an error")")
        case "Interrupt":
            return (.turnEnded, "Interrupted")
        case "SubagentStop", "SessionEnd":
            return (.ended, nil)
        default:
            return nil
        }
    }

    static func activity(tool: String, input: ToolInput?) -> String {
        let file = input?.filePath ?? input?.notebookPath
        let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
        switch tool {
        case "Read": return "Reading \(name ?? "a file")"
        case "Edit", "MultiEdit", "NotebookEdit": return "Editing \(name ?? "a file")"
        case "Write": return "Writing \(name ?? "a file")"
        case "Bash": return input?.command.flatMap { AgentMessage.line($0) }.map { "Running \($0)" } ?? "Running a command"
        case "Grep": return input?.pattern.map { "Searching for \($0)" } ?? "Searching"
        case "Glob": return input?.pattern.map { "Finding \($0)" } ?? "Finding files"
        case "WebFetch": return "Fetching \(input?.url.flatMap { URL(string: $0)?.host() } ?? "a page")"
        case "WebSearch": return input?.query.map { "Searching the web for \($0)" } ?? "Searching the web"
        case "Agent", "Task": return "Starting \(input?.subagentType ?? "a subagent")"
        default:
            let parts = tool.components(separatedBy: "__")
            if parts.count == 3, parts[0] == "mcp" { return "Using \(parts[2]) (\(parts[1]))" }
            return "Using \(tool)"
        }
    }

    /// Fields of the wrong type are read as missing, so a new or changed
    /// field in Claude Code doesn't drop the whole event.
    struct Payload: Decodable {
        var sessionID: String?
        var hookEventName: String?
        var cwd: String?
        var agentID: String?
        var agentType: String?
        var sessionTitle: String?
        var toolName: String?
        var toolInput: ToolInput?
        var notificationType: String?
        var message: String?
        var error: String?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id", hookEventName = "hook_event_name", cwd
            case agentID = "agent_id", agentType = "agent_type", sessionTitle = "session_title"
            case toolName = "tool_name", toolInput = "tool_input", notificationType = "notification_type"
            case message, error
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            func string(_ key: CodingKeys) -> String? { try? values.decodeIfPresent(String.self, forKey: key) }
            sessionID = string(.sessionID)
            hookEventName = string(.hookEventName)
            cwd = string(.cwd)
            agentID = string(.agentID)
            agentType = string(.agentType)
            sessionTitle = string(.sessionTitle)
            toolName = string(.toolName)
            toolInput = try? values.decodeIfPresent(ToolInput.self, forKey: .toolInput)
            notificationType = string(.notificationType)
            message = string(.message)
            error = string(.error)
        }
    }

    struct ToolInput: Decodable {
        var filePath: String?
        var notebookPath: String?
        var command: String?
        var pattern: String?
        var url: String?
        var query: String?
        var subagentType: String?

        enum CodingKeys: String, CodingKey {
            case filePath = "file_path", notebookPath = "notebook_path", command, pattern, url, query
            case subagentType = "subagent_type"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            func string(_ key: CodingKeys) -> String? { try? values.decodeIfPresent(String.self, forKey: key) }
            filePath = string(.filePath)
            notebookPath = string(.notebookPath)
            command = string(.command)
            pattern = string(.pattern)
            url = string(.url)
            query = string(.query)
            subagentType = string(.subagentType)
        }

        var detail: String? {
            command ?? filePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? notebookPath ?? url ?? pattern ?? query
        }
    }
}
