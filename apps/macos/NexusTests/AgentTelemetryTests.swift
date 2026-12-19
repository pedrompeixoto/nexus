import Foundation
import Testing
@testable import Nexus

nonisolated enum TelemetryFixtures {
    static let start = Date(timeIntervalSince1970: 1_780_000_000)

    static func event(
        _ name: String, session: String = "s1", agent: String? = nil, prompt: String? = "p1", after seconds: Double = 0,
        _ attributes: [String: TelemetryValue] = [:]
    ) -> TelemetryEvent {
        var attributes = attributes
        attributes["prompt.id"] = prompt.map(TelemetryValue.text)
        return TelemetryEvent(
            source: .claudeCode, name: name, time: start.addingTimeInterval(seconds), sessionID: session, agentID: agent, attributes: attributes
        )
    }

    static func modelCall(
        session: String = "s1", agent: String? = nil, prompt: String? = "p1", after seconds: Double = 0, input: Double = 10, cached: Double = 90,
        output: Double = 5, cost: Double = 0.5, window: Double = 200
    ) -> TelemetryEvent {
        event("api_request", session: session, agent: agent, prompt: prompt, after: seconds, [
            "model": .text("claude-opus-5-5"), "input_tokens": .number(input), "cache_read_tokens": .number(cached),
            "output_tokens": .number(output), "cost_usd": .number(cost), "context_window_size": .number(window), "duration_ms": .number(1500),
        ])
    }

    /// As Claude Code 2 sends them, with made-up account details.
    static let export = Data(#"""
    {"resourceLogs":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"claude-code"}}]},"scopeLogs":[{"scope":{"name":"x"},"logRecords":[
      {"timeUnixNano":"1797640244210000000","observedTimeUnixNano":"1797640244210000000","body":{"stringValue":"claude_code.api_request"},"attributes":[
        {"key":"user.id","value":{"stringValue":"u"}},{"key":"user.email","value":{"stringValue":"someone@example.com"}},
        {"key":"organization.id","value":{"stringValue":"o"}},{"key":"session.id","value":{"stringValue":"5d051f3e-256e"}},
        {"key":"event.timestamp","value":{"stringValue":"2026-12-19T00:30:44.210Z"}},{"key":"event.sequence","value":{"intValue":13}},
        {"key":"prompt.id","value":{"stringValue":"b13cb92d"}},{"key":"model","value":{"stringValue":"claude-haiku-5-5"}},
        {"key":"input_tokens","value":{"intValue":2}},{"key":"output_tokens","value":{"intValue":"81"}},
        {"key":"cache_creation_tokens","value":{"intValue":6516}},{"key":"cost_usd","value":{"doubleValue":0.0008552}},
        {"key":"context_window_size","value":{"intValue":1000000}},{"key":"query_source","value":{"stringValue":"agent:builtin:general-purpose"}},
        {"key":"agent_id","value":{"stringValue":"a6abf63ed493496d0"}},{"key":"sources","value":{"arrayValue":{"values":[{"stringValue":"a"},{"intValue":1}]}}},
        {"key":"empty","value":{"arrayValue":{}}},{"key":"nothing","value":{}}],"droppedAttributesCount":0},
      {"timeUnixNano":"1797640244211000000","body":{"stringValue":"claude_code.tool_result"},"attributes":[
        {"key":"session.id","value":{"stringValue":"5d051f3e-256e"}},{"key":"tool_name","value":{"stringValue":"Read"}},
        {"key":"success","value":{"stringValue":"false"}},{"key":"duration_ms","value":{"stringValue":"7"}},
        {"key":"tool_input","value":{"stringValue":"{\"file_path\":\"/tmp/note.txt\"}"}}]},
      {"body":{"stringValue":"other_app.event"},"attributes":[{"key":"session.id","value":{"stringValue":"x"}}]},
      {"body":{"stringValue":"claude_code.no_session"}}]},{}]},{}]}
    """#.utf8)
}

private typealias F = TelemetryFixtures

struct OTLPLogsTests {
    @Test func readsClaudeCodesEvents() throws {
        let events = try OTLPLogs.events(from: F.export, receivedAt: F.start)
        #expect(events.map(\.name) == ["api_request", "tool_result"])
        let call = events[0]
        #expect(call.kind == .modelCall)
        #expect(call.sessionID == "5d051f3e-256e")
        #expect(call.agentID == "a6abf63ed493496d0")
        #expect(call.agentName == "general-purpose")
        #expect(call.inputTokens == 6518)
        #expect(call.outputTokens == 81)
        #expect(call.cost == 0.0008552)
        #expect(abs(call.time.timeIntervalSince1970 - 1_797_640_244.21) < 0.001)
        #expect(call.text("sources") == "[a, 1]")
        #expect(call.text("empty") == "[]")

        let tool = events[1]
        #expect(tool.failed)
        #expect(tool.duration == 0.007)
        #expect(tool.toolDetail == "note.txt")
        #expect(abs(tool.time.timeIntervalSince1970 - 1_797_640_244.211) < 0.001)
    }

    @Test func dropsWhoTheUserIs() throws {
        for event in try OTLPLogs.events(from: F.export, receivedAt: F.start) {
            #expect(!event.attributes.keys.contains { $0.hasPrefix("user.") || $0.hasPrefix("organization.") })
        }
    }

    @Test func refusesWhatIsntAnExport() {
        #expect(throws: (any Error).self) { try OTLPLogs.events(from: Data("[]".utf8), receivedAt: F.start) }
    }
}

struct HTTPRequestReaderTests {
    private func requests(_ chunks: [String], maxBodyBytes: Int = 100) throws -> [HTTPRequest] {
        var reader = HTTPRequestReader(maxBodyBytes: maxBodyBytes)
        var requests: [HTTPRequest] = []
        for chunk in chunks {
            reader.append(Data(chunk.utf8))
            while let request = try reader.next() { requests.append(request) }
        }
        return requests
    }

    @Test func readsRequestsHoweverTheyAreSplit() throws {
        let text = "POST /v1/logs HTTP/1.1\r\nHost: a\r\nContent-Length: 4\r\n\r\nbodyPOST /b HTTP/1.1\r\ncontent-length:2\r\n\r\nhi"
        let whole = try requests([text])
        #expect(whole.map(\.path) == ["/v1/logs", "/b"])
        #expect(whole.map { String(decoding: $0.body, as: UTF8.self) } == ["body", "hi"])
        #expect(whole[0].headers == ["host": "a", "content-length": "4"])
        #expect(try requests(text.map(String.init)) == whole)
    }

    @Test(arguments: [
        ("nonsense\r\n\r\n", HTTPRequestReader.Failure.malformed),
        ("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n", .malformed),
        ("POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n", .malformed),
        ("POST / HTTP/1.1\r\nContent-Length: 101\r\n\r\n", .tooLarge),
        ("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n", .lengthRequired),
        ("POST / HTTP/1.1\r\n\r\n", .lengthRequired),
        (String(repeating: "a", count: HTTPRequestReader.maxHeaderBytes), .tooLarge),
    ])
    func refusesWhatItCantRead(text: String, failure: HTTPRequestReader.Failure) {
        #expect(throws: failure) { try requests([text]) }
    }
}

struct TelemetryReceiverTests {
    private func post(
        _ port: UInt16, path: String = "/v1/logs", body: Data = F.export, headers: [String: String] = ["Content-Type": "application/json"]
    ) async throws -> Int {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = body
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (_, response) = try await URLSession.shared.data(for: request)
        return try #require(response as? HTTPURLResponse).statusCode
    }

    @Test func deliversEventsFromThisMacOnly() async throws {
        let (batches, continuation) = AsyncStream.makeStream(of: [TelemetryEvent].self)
        let receiver = TelemetryReceiver(port: 0) { continuation.yield($0) }
        let port = try await receiver.start()
        defer { receiver.stop() }

        #expect(try await post(port, headers: ["Content-Type": "application/json", "Origin": "https://example.com"]) == 403)
        #expect(try await post(port, headers: ["Content-Type": "text/plain"]) == 415)
        #expect(try await post(port, path: "/v1/traces") == 404)
        #expect(try await post(port, body: Data("{".utf8)) == 400)
        #expect(try await post(port) == 200)
        #expect(try await post(port) == 200)
        var iterator = batches.makeAsyncIterator()
        #expect(await iterator.next()?.map(\.name) == ["api_request", "tool_result"])
        #expect(await iterator.next()?.count == 2)
    }

    @Test func refusesAnotherHostName() {
        var request = HTTPRequest(method: "POST", path: "/v1/logs", headers: ["host": "evil.example:47318", "content-type": "application/json"], body: Data())
        #expect(TelemetryReceiver.refusal(of: request) == "403 Forbidden")
        request.headers["host"] = "127.0.0.1:47318"
        #expect(TelemetryReceiver.refusal(of: request) == nil)
    }
}

@MainActor
struct AgentTelemetryTests {
    private let telemetry = AgentTelemetry()

    @Test func addsUpEachSessionAndAgent() throws {
        telemetry.receive([
            F.event("user_prompt", ["prompt": .text("Do it")]),
            F.modelCall(after: 1),
            F.modelCall(agent: "a1", after: 2, cost: 0.25),
            F.event("tool_result", agent: "a1", after: 3, ["success": .text("false"), "agent.name": .text("Explore")]),
            F.modelCall(session: "s2", after: 4),
        ])
        #expect(telemetry.totals.cost == 1.25)
        let session = try #require(telemetry.sessions["claude-code:s1"])
        #expect(session.stats.tokens == 210)
        #expect(session.stats.cost == 0.75)
        #expect(session.agents["claude-code:s1"]?.cost == 0.5)
        #expect(session.agents["claude-code:a1"]?.toolFailures == 1)
        #expect(session.agentNames == ["claude-code:a1": "Explore"])
        // A subagent has a context of its own.
        #expect(session.context?.fraction == 0.5)
        #expect(session.context?.time == F.start.addingTimeInterval(1))
    }

    @Test func groupsTurnsByPrompt() throws {
        telemetry.receive([
            F.event("plugin_loaded", prompt: nil),
            F.event("user_prompt", after: 1, ["prompt": .text("First")]),
            F.event("tool_result", after: 3),
            F.modelCall(after: 2),
            F.event("assistant_response", after: 4, ["response": .text("Done")]),
            F.event("assistant_response", agent: "a1", after: 4, ["response": .text("For the main agent")]),
            F.event("user_prompt", prompt: "p2", after: 5, ["prompt": .text("<task-notification><task-id>1</task-id></task-notification>")]),
            F.event("assistant_response", prompt: "p2", after: 6, ["response": .text("It finished")]),
            F.event("user_prompt", prompt: "p3", after: 7, ["prompt": .text("Second")]),
            F.event("tool_result", after: 8),
        ])
        let turns = try #require(telemetry.sessions["claude-code:s1"]?.turns)
        #expect(turns.map { $0.prompt?.message } == ["First", "Second"])
        #expect(turns[0].replies.map(\.message) == ["Done", "It finished"])
        #expect(turns[0].steps.map(\.name) == ["api_request", "tool_result", "tool_result"])
        #expect(turns[0].stats.prompts == 1)
        #expect(turns[1].steps.isEmpty)
    }

    @Test func aBatchSentAgainCountsOnce() {
        var call = F.modelCall()
        call.attributes["event.sequence"] = .number(4)
        telemetry.receive([call])
        telemetry.receive([call])
        #expect(telemetry.events.count == 1)
    }

    @Test func keepsTheNewestEvents() {
        telemetry.receive((0 ..< AgentTelemetry.maxEvents + 600).map { F.event("hook", after: Double($0)) })
        #expect(telemetry.events.count == AgentTelemetry.maxEvents)
        #expect(telemetry.events.last?.id == AgentTelemetry.maxEvents + 600)
        #expect(telemetry.totals.events == AgentTelemetry.maxEvents + 600)
    }

    @Test func addsWhatAHookIsWaitingFor() {
        telemetry.receive(AgentEvent(source: .claudeCode, sessionID: "a1", parentID: "s1", kind: .needsInput, activity: "Asking to use Bash", timestamp: F.start))
        telemetry.receive(AgentEvent(source: .claudeCode, sessionID: "s1", kind: .toolStarted, timestamp: F.start))
        #expect(telemetry.events.map(\.name) == ["needs_input"])
        #expect(telemetry.events.first?.agentID == "a1")
        #expect(telemetry.events.first?.text("activity") == "Asking to use Bash")
    }

    @Test func countsEventsPerMinute() {
        telemetry.receive([F.event("a"), F.event("b", after: 61), F.event("c", after: 70)])
        let counts = telemetry.activity(at: F.start.addingTimeInterval(90))
        #expect(counts.suffix(2) == [1, 2])
        #expect(counts.count == AgentTelemetry.minutes)
    }
}

struct ClaudeCodeTelemetryTests {
    private let telemetry = ClaudeCodeTelemetry()

    private func parse(_ text: String) throws -> JSONValue { try JSONValue.parse(Data(text.utf8)) }

    @Test func addsItsVariablesAndTakesThemOut() throws {
        for text in [#"{}"#, #"{"model":"opus","env":{"FOO":"1"}}"#] {
            let settings = try parse(text)
            #expect(!telemetry.isSet(in: settings))
            let added = try telemetry.adding(to: settings)
            #expect(telemetry.isSet(in: added))
            #expect(telemetry.conflict(in: added) == nil)
            #expect(added["env"]?["OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"]?.stringValue == "http://127.0.0.1:47318/v1/logs")
            #expect(try telemetry.adding(to: added) == added)
            let (removed, changed) = telemetry.removing(from: added)
            #expect(changed)
            #expect(removed == settings)
        }
    }

    @Test(arguments: [
        #"{"env":{"OTEL_EXPORTER_OTLP_ENDPOINT":"https://collector.example"}}"#,
        #"{"env":{"OTEL_TRACES_EXPORTER":"otlp"}}"#,
        #"{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"0"}}"#,
    ])
    func leavesTheUsersOwnTelemetryAlone(text: String) throws {
        let settings = try parse(text)
        #expect(telemetry.conflict(in: settings) != nil)
        #expect(try telemetry.adding(to: settings) == settings)
        #expect(telemetry.removing(from: settings).0 == settings)
    }

    @Test func keepsTelemetryOnForAnotherExporter() throws {
        var added = try telemetry.adding(to: parse("{}"))
        guard case var .object(root) = added, case var .object(env) = root[0].value else { return }
        env.append(.init(key: "OTEL_METRICS_EXPORTER", value: .string("console")))
        root[0].value = .object(env)
        added = .object(root)
        let (removed, _) = telemetry.removing(from: added)
        #expect(removed["env"]?["OTEL_METRICS_EXPORTER"]?.stringValue == "console")
        #expect(removed["env"]?["CLAUDE_CODE_ENABLE_TELEMETRY"]?.stringValue == "1")
        #expect(removed["env"]?["OTEL_LOGS_EXPORTER"] == nil)
    }

    @Test func connectsHooksAndTelemetryInOneStep() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        let original = Data("{\n  \"model\": \"opus\"\n}\n".utf8)
        try original.write(to: file)
        let helper = URL(fileURLWithPath: "/tmp/nexus-hook")
        // Connected before Nexus knew about telemetry.
        try ClaudeCodeHooks(settingsURL: file, helperURL: helper).connect()
        let hooks = ClaudeCodeHooks(settingsURL: file, helperURL: helper, telemetry: telemetry)
        #expect(try hooks.connection() == .partlyConnected)
        try hooks.connect()
        #expect(try hooks.connection() == .connected)
        try hooks.disconnect()
        #expect(try Data(contentsOf: file) == original)
    }
}
