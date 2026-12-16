import Foundation
import Testing
@testable import Nexus

func claudePayload(_ event: String, session: String = "sess-1", cwd: String = "/Users/example/Projects/orbit", _ extra: [String: Any] = [:]) -> Data {
    var json: [String: Any] = [
        "session_id": session,
        "transcript_path": "/Users/example/.claude/projects/orbit/\(session).jsonl",
        "cwd": cwd,
        "permission_mode": "default",
        "hook_event_name": event,
    ]
    json.merge(extra) { _, new in new }
    return try! JSONSerialization.data(withJSONObject: json)
}

func claudeMessage(_ payload: Data) -> Data {
    Data("claude-code\n".utf8) + payload
}

struct ClaudeCodeAdapterTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func event(_ name: String, _ extra: [String: Any] = [:]) throws -> AgentEvent? {
        try ClaudeCodeAdapter.event(from: claudePayload(name, extra), at: now)
    }

    @Test func sessionStartStartsTheSessionWithItsTitle() throws {
        let started = try #require(try event("SessionStart", ["source": "startup", "session_title": "Refactor the parser", "model": "claude-opus-5-5"]))
        #expect(started == AgentEvent(
            source: .claudeCode, sessionID: "sess-1", kind: .started, cwd: "/Users/example/Projects/orbit",
            name: "Refactor the parser", timestamp: now
        ))
    }

    @Test func agentSessionKeepsItsAgentType() throws {
        let started = try #require(try event("SessionStart", ["agent_type": "team-lead"]))
        #expect(started.sessionID == "sess-1")
        #expect(started.parentID == nil)
        #expect(started.agentType == "team-lead")
    }

    @Test func userPromptSubmitIsWorking() throws {
        let submitted = try #require(try event("UserPromptSubmit", ["prompt": "Fix the flaky test"]))
        #expect(submitted.kind == .promptSubmitted)
        #expect(submitted.activity == "Thinking")
    }

    @Test(arguments: [
        ("Edit", ["file_path": "/Users/example/Projects/orbit/Sources/Parser.swift"], "Editing Parser.swift"),
        ("MultiEdit", ["file_path": "/tmp/a.txt"], "Editing a.txt"),
        ("Write", ["file_path": "/tmp/notes.md", "content": "x"], "Writing notes.md"),
        ("Read", ["file_path": "/tmp/README.md"], "Reading README.md"),
        ("NotebookEdit", ["notebook_path": "/tmp/plot.ipynb"], "Editing plot.ipynb"),
        ("Bash", ["command": "swift test\n--parallel", "description": "Run tests"], "Running swift test"),
        ("Grep", ["pattern": "TODO"], "Searching for TODO"),
        ("Glob", ["pattern": "**/*.swift"], "Finding **/*.swift"),
        ("WebFetch", ["url": "https://example.com/docs/page"], "Fetching example.com"),
        ("WebSearch", ["query": "swift testing"], "Searching the web for swift testing"),
        ("Agent", ["subagent_type": "Explore", "prompt": "look"], "Starting Explore"),
        ("mcp__linear__get_issue", ["id": "ABC-1"], "Using get_issue (linear)"),
        ("TodoWrite", [:], "Using TodoWrite"),
    ])
    func preToolUseDescribesTheTool(tool: String, input: [String: String], activity: String) throws {
        let started = try #require(try event("PreToolUse", ["tool_name": tool, "tool_input": input, "tool_use_id": "toolu_1"]))
        #expect(started.kind == .toolStarted)
        #expect(started.activity == activity)
    }

    @Test func postToolUseKeepsTheToolAsTheActivity() throws {
        let finished = try #require(try event("PostToolUse", [
            "tool_name": "Edit", "tool_input": ["file_path": "/tmp/Parser.swift"], "tool_response": ["ok": true],
        ]))
        #expect(finished.kind == .toolFinished)
        #expect(finished.activity == "Editing Parser.swift")
        let failed = try #require(try event("PostToolUseFailure", ["tool_name": "Bash", "tool_input": ["command": "make"], "error": "Exit code 2"]))
        #expect(failed.kind == .toolFinished)
        #expect(failed.activity == "Running make")
    }

    @Test func askingAQuestionNeedsMe() throws {
        let asking = try #require(try event("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": []]]))
        #expect(asking.kind == .needsInput)
        #expect(asking.activity == "Asking you a question")
        let answered = try #require(try event("PostToolUse", ["tool_name": "AskUserQuestion"]))
        #expect(answered.kind == .toolFinished)
    }

    @Test func permissionRequestNeedsMe() throws {
        let request = try #require(try event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "rm -rf build"]]))
        #expect(request.kind == .needsInput)
        #expect(request.activity == "Asking to use Bash: rm -rf build")
        #expect(!request.isReminder)
    }

    @Test(arguments: ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"])
    func notificationsThatWaitForMeNeedMe(type: String) throws {
        let notification = try #require(try event("Notification", ["notification_type": type, "message": "Claude needs your permission to use Bash"]))
        #expect(notification.kind == .needsInput)
        #expect(notification.activity == "Claude needs your permission to use Bash")
        #expect(notification.isReminder)
    }

    @Test func idlePromptIsIdleAndOtherNotificationsAreIgnored() throws {
        #expect(try event("Notification", ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"])?.kind == .turnEnded)
        #expect(try event("Notification", ["notification_type": "auth_success", "message": "Signed in"]) == nil)
        #expect(try event("Notification", ["message": "No type"]) == nil)
    }

    @Test func stopInterruptAndStopFailureEndTheTurn() throws {
        let stop = try #require(try event("Stop", ["stop_hook_active": false, "last_assistant_message": "Done."]))
        #expect(stop.kind == .turnEnded)
        #expect(stop.activity == nil)
        #expect(try event("Interrupt", ["source": "user", "reason": "stop"])?.activity == "Interrupted")
        let failure = try #require(try event("StopFailure", ["error": "rate_limit", "error_details": "429"]))
        #expect(failure.kind == .turnEnded)
        #expect(failure.activity == "Stopped: rate_limit")
    }

    @Test func subagentEventsNestUnderTheirSession() throws {
        let start = try #require(try event("SubagentStart", ["agent_id": "agent-7", "agent_type": "Explore"]))
        #expect(start.sessionID == "agent-7")
        #expect(start.parentID == "sess-1")
        #expect(start.kind == .started)
        #expect(start.agentType == "Explore")

        let tool = try #require(try event("PreToolUse", ["agent_id": "agent-7", "agent_type": "Explore", "tool_name": "Read", "tool_input": ["file_path": "/tmp/x.swift"]]))
        #expect(tool.sessionID == "agent-7")
        #expect(tool.parentID == "sess-1")

        let stop = try #require(try event("SubagentStop", ["agent_id": "agent-7", "agent_type": "Explore", "agent_transcript_path": "/tmp/a.jsonl"]))
        #expect(stop.kind == .ended)
        #expect(stop.parentID == "sess-1")
    }

    @Test func sessionEndEndsTheSession() throws {
        let end = try #require(try event("SessionEnd", ["reason": "prompt_input_exit"]))
        #expect(end.kind == .ended)
        #expect(end.parentID == nil)
    }

    @Test func unknownEventsAreIgnored() throws {
        #expect(try event("PreCompact") == nil)
    }

    @Test func wrongTypedFieldsAreReadAsMissing() throws {
        let started = try #require(try event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": 42], "session_title": ["x"]]))
        #expect(started.activity == "Running a command")
        #expect(started.name == nil)
    }

    @Test func rejectsPayloadsWithoutAUsableSessionID() {
        #expect(throws: (any Error).self) { try ClaudeCodeAdapter.event(from: claudePayload("Stop", session: "../../etc"), at: now) }
        #expect(throws: (any Error).self) { try ClaudeCodeAdapter.event(from: claudePayload("Stop", session: ""), at: now) }
        #expect(throws: (any Error).self) { try ClaudeCodeAdapter.event(from: Data("[1,2]".utf8), at: now) }
    }

    @Test func dropsRelativeCwdsAndInvalidAgentIDs() throws {
        let event = try #require(try ClaudeCodeAdapter.event(
            from: claudePayload("Stop", cwd: "relative/path", ["agent_id": "bad id with spaces"]), at: now
        ))
        #expect(event.cwd == nil)
        #expect(event.sessionID == "sess-1")
        #expect(event.parentID == nil)
    }

    @Test func capsLongText() throws {
        let long = String(repeating: "a", count: 5000)
        let event = try #require(try event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": long], "session_title": long]))
        #expect(event.activity!.count == 200)
        #expect(event.name!.count == 100)
    }
}

struct AgentMessageTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func decodesAClaudeCodeMessage() throws {
        let event = try AgentMessage.decode(claudeMessage(claudePayload("Stop")), receivedAt: now)
        #expect(event?.kind == .turnEnded)
        #expect(event?.source == .claudeCode)
    }

    @Test func rejectsOversizedMessages() {
        let huge = claudeMessage(Data(repeating: UInt8(ascii: " "), count: AgentMessage.maxPayloadBytes + 1))
        #expect(throws: AgentMessage.Failure.tooLarge) { try AgentMessage.decode(huge, receivedAt: now) }
    }

    @Test func rejectsMessagesWithoutAKnownSource() {
        #expect(throws: AgentMessage.Failure.missingSource) { try AgentMessage.decode(claudePayload("Stop"), receivedAt: now) }
        #expect(throws: AgentMessage.Failure.unknownSource) {
            try AgentMessage.decode(Data("other-cli\n{}".utf8), receivedAt: now)
        }
    }

    @Test func rejectsMalformedPayloads() {
        for payload in ["", "not json", "{\"session_id\": 1}", "{\"hook_event_name\": \"Stop\"}", "\u{0}\u{1}"] {
            #expect(throws: AgentMessage.Failure.malformed) {
                try AgentMessage.decode(Data("claude-code\n\(payload)".utf8), receivedAt: now)
            }
        }
    }
}
