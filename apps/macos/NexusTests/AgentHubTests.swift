import SwiftUI
import Testing
@testable import Nexus

struct PixelPathTests {
    @Test func readsRelativeAndAbsoluteLines() {
        let path = PixelPath("M2 3h4v5H2z").path
        #expect(path.boundingRect == CGRect(x: 2, y: 3, width: 4, height: 5))
        #expect(path.contains(CGPoint(x: 3, y: 4)))
    }

    @Test func continuesFromTheStartOfAClosedShape() {
        // After z, the next m counts from where the shape started.
        let path = PixelPath("M1 1h2v2h-2zm10 0h2v2h-2z").path
        #expect(path.boundingRect == CGRect(x: 1, y: 1, width: 12, height: 2))
        #expect(path.contains(CGPoint(x: 12, y: 2)))
        #expect(!path.contains(CGPoint(x: 7, y: 2)))
    }

    @Test func readsNumbersWithoutALeadingZero() {
        #expect(PixelPath("M34 61h34v.5H34zm0 .5h.5v22H34z").path.boundingRect == CGRect(x: 34, y: 61, width: 34, height: 22.5))
    }

    @Test func everyPictureStaysInItsFrame() {
        func bounds(_ layers: [PixelLayer]) -> CGRect { layers.reduce(.null) { $0.union($1.shape.path.boundingRect) } }
        let sprite = CGRect(x: 0, y: 0, width: 48, height: 48)
        for layers in [AgentArt.cat, AgentArt.leftPaw, AgentArt.rightPaw, AgentArt.catKeyboard, AgentArt.outerArm, AgentArt.innerArm] {
            #expect(sprite.contains(bounds(layers)))
        }
        for x in [0, AgentArt.typingReach] {
            for y in [0, AgentArt.typingLift] { #expect(sprite.contains(bounds(AgentArt.typingPaw).offsetBy(dx: x, dy: y))) }
        }
        for reach in [CGPoint.zero, AgentArt.waveReach] {
            #expect(sprite.contains(bounds(AgentArt.wavingPaw).offsetBy(dx: reach.x, dy: reach.y)))
        }
        #expect(bounds(AgentArt.room) == CGRect(x: 0, y: 0, width: 240, height: 120))
        for layers in [AgentArt.chair, AgentArt.monitor, AgentArt.desk, AgentArt.deskKeyboard] {
            #expect(CGRect(x: 0, y: 0, width: 72, height: 120).contains(bounds(layers)))
        }
    }
}

struct CatScheduleTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000.3)

    private func poses(_ schedule: CatSchedule, _ count: Int = 40) -> [CatPose] {
        schedule.entries(from: start, mode: .normal).prefix(count).map { schedule.pose(at: $0) }
    }

    @Test(arguments: [AgentMood.working, .needsMe], [0, 37, 99] as [UInt64]) func everyEntryChangesThePose(mood: AgentMood, seed: UInt64) {
        let schedule = CatSchedule(mood: mood, seed: seed)
        let entries = Array(schedule.entries(from: start, mode: .normal).prefix(40))
        #expect(entries.first == start)
        #expect(zip(entries, entries.dropFirst()).allSatisfy { $0 < $1 })
        let poses = poses(schedule)
        #expect(zip(poses, poses.dropFirst()).allSatisfy { $0 != $1 })
    }

    @Test func workingCatsTypeAndWaitingCatsWave() {
        let working = poses(CatSchedule(mood: .working))
        #expect(working.contains { $0.paws == .leftLifted } && working.contains { $0.paws == .rightLifted })
        #expect(working.contains { !$0.isLit })
        let waiting = poses(CatSchedule(mood: .needsMe))
        #expect(waiting.contains { $0.paws == .waveOut } && waiting.contains { $0.paws == .waveIn })
        #expect(waiting.contains { $0.paws == .resting })
    }

    @Test func catsDoNotMoveInStep() {
        let times = (0 ..< 40).map { start.addingTimeInterval(Double($0) * 0.1) }
        let (one, other) = (CatSchedule(mood: .working, seed: 1), CatSchedule(mood: .working, seed: 50))
        #expect(times.map { one.pose(at: $0) } != times.map { other.pose(at: $0) })
    }

    @Test func stillCatsNeverRedraw() {
        #expect(Array(CatSchedule(mood: .idle).entries(from: start, mode: .normal)) == [start])
        #expect(Array(CatSchedule(mood: .finished).entries(from: start, mode: .normal)) == [start])
        #expect(Array(CatSchedule(mood: .working).entries(from: start, mode: .lowFrequency)) == [start])
    }

    @Test func reducedMotionKeepsThePoseButNotTheMovement() {
        for (mood, paws) in [(AgentMood.working, CatPose.Paws.onKeys), (.needsMe, .waveOut)] {
            let schedule = CatSchedule(mood: mood, seed: 42, isStill: true)
            #expect(Array(schedule.entries(from: start, mode: .normal)) == [start])
            for second in 0 ..< 10 {
                #expect(schedule.pose(at: start.addingTimeInterval(Double(second) * 0.7)) == CatPose(paws: paws))
            }
        }
    }
}

struct AgentFormatTests {
    @Test func formatsClocksAndAges() {
        #expect(AgentFormat.clock(33) == "0:33")
        #expect(AgentFormat.clock(605) == "10:05")
        #expect(AgentFormat.clock(3753) == "1:02:33")
        #expect(AgentFormat.clock(-4) == "0:00")
        let now = Date()
        #expect(AgentFormat.ago(now.addingTimeInterval(-20), now: now) == "just now")
        #expect(AgentFormat.ago(now.addingTimeInterval(-300), now: now) == "5m ago")
        #expect(AgentFormat.ago(now.addingTimeInterval(-7300), now: now) == "2h ago")
    }

    @Test func namesASessionTheSameWayEveryTime() {
        #expect(AgentSession.nickname(for: "5d051f3e") == AgentSession.nickname(for: "5d051f3e"))
        #expect(Set((0 ..< 50).map { AgentSession.nickname(for: "session-\($0)") }).count > 35)
    }

    @Test func everyCopyOfTheAppHasItsOwnPort() {
        #expect(AgentPaths.telemetryPort(appName: nil) == TelemetryReceiver.defaultPort)
        #expect(AgentPaths.telemetryPort(appName: "Nexus") == TelemetryReceiver.defaultPort)
        let copies = ["Nexus Dev", "Nexus QA", "Nexus Dev PER-120"].map { AgentPaths.telemetryPort(appName: $0) }
        #expect(Set(copies + [TelemetryReceiver.defaultPort]).count == 4)
    }

    @Test func showsMoreDesksOnWiderScreens() {
        #expect(AgentRoomView.columns(for: 200) == 1)
        #expect(AgentRoomView.columns(for: 500) == 2)
        #expect(AgentRoomView.columns(for: 800) == 3)
        #expect(AgentRoomView.columns(for: 3000) == 3)
    }
}

struct AgentCardTests {
    private func agent(_ id: String, parent: String? = nil, _ status: AgentStatus, updated: Double = 0) -> AgentSession {
        let time = TelemetryFixtures.start.addingTimeInterval(updated)
        return AgentSession(
            id: "claude-code:\(id)", source: .claudeCode, sessionID: id, parentID: parent.map { "claude-code:\($0)" }, status: status,
            startedAt: time, updatedAt: time
        )
    }

    @Test func listsRunningSubagentsAndTheNewestFinishedOnes() {
        let finished = (1 ... 5).map { agent("f\($0)", parent: "s", .ended, updated: Double($0)) }
        let card = AgentCard(session: agent("s", .idle), children: finished + [agent("r", parent: "s", .working)])
        #expect(card.subagents.map(\.sessionID) == ["r", "f5", "f4", "f3"])
        #expect(card.hiddenSubagents == 2)
    }

    @Test func takesTheMostUrgentMoodOfItsAgents() {
        let idle = agent("s", .idle)
        #expect(AgentCard(session: idle, children: []).mood == .idle)
        #expect(AgentCard(session: idle, children: [agent("a", parent: "s", .working)]).mood == .working)
        #expect(AgentCard(session: idle, children: [agent("a", parent: "s", .working), agent("b", parent: "s", .needsMe)]).mood == .needsMe)
        // A subagent that finished doesn't mean its session did.
        #expect(AgentCard(session: idle, children: [agent("a", parent: "s", .ended)]).mood == .idle)
        var done = idle
        done.finishedAt = done.updatedAt
        #expect(AgentCard(session: done, children: []).mood == .finished)
    }

    @Test func filtersEventsBySessionAndSubagent() {
        let events = [
            TelemetryFixtures.modelCall(session: "s"), TelemetryFixtures.modelCall(session: "s", agent: "a"),
            TelemetryFixtures.modelCall(session: "t"),
        ]
        #expect(events.filter(AgentFilter(nil).includes).count == 3)
        #expect(events.filter(AgentFilter(agent("s", .idle)).includes).count == 2)
        #expect(events.filter(AgentFilter(agent("a", parent: "s", .idle)).includes).count == 1)
    }

    @Test func searchesNamesAndDetails() {
        let event = TelemetryFixtures.event("tool_result", ["tool_name": .text("Bash"), "tool_input": .text("{\"command\":\"npm test\"}")])
        func finds(_ search: String, sessionName: String? = nil) -> Bool { !EventSearch(search).filter([event]) { _ in sessionName }.isEmpty }
        #expect(finds(""))
        #expect(finds("bash NPM"))
        #expect(finds("otter test", sessionName: "brave-otter"))
        #expect(!finds("bash yarn", sessionName: "brave-otter"))
    }

    @Test(arguments: [
        "CAFÉ", "cafe", "Cafe\u{301}", "résumé", "RESUME", "über", "uber", "Straße", "STRASSE", "istanbul", "İstanbul", "日本", "ﬁle", "file",
        "ｗｉｄｅ", "wide", "naïve.txt", "\"command\"", "\\n", "🦦", "tool_name", "Bash", "bashtool", "resultBash", "한국", "Ω", "ω", "",
    ]) func findsWhatAStandardSearchFinds(search: String) {
        let values = ["café Résumé.md", "ÜBER naive.txt", "Straße", "Istanbul", "日本語 한국어", "ﬁle ｗｉｄｅ", "{\"command\":\"a\\nb\"}", "🦦 ω", "plain"]
        for value in values {
            let event = TelemetryFixtures.event("tool_result", ["tool_name": .text("Bash"), "tool_input": .text(value)])
            let texts = [event.name, event.title] + event.attributes.flatMap { [$0.key, $0.value.text] }
            let expected = search.isEmpty || texts.contains { $0.localizedStandardContains(search) }
            #expect(!EventSearch(search).filter([event]) { _ in nil }.isEmpty == expected, "\(search) in \(value)")
        }
    }

    @MainActor @Test func searchesThousandsOfEventsWithinAKeystroke() {
        let telemetry = AgentTelemetry()
        let output = String(repeating: "Some output of a tool, with a path such as /Users/example/Projects. ", count: 20)
        telemetry.receive((0 ..< AgentTelemetry.maxEvents).map { number in
            TelemetryFixtures.event("tool_result", session: "s\(number % 20)", ["tool_name": .text("Bash"), "tool_input": .text("\(output)\(number)")])
        })
        var found: [TelemetryEvent] = []
        let time = ContinuousClock().measure { found = EventSearch("bash 4999").filter(telemetry.events) { $0 } }
        #expect(found.count == 1)
        #expect(time < .milliseconds(500))
    }

    @Test func addsUpInsights() {
        func tool(_ name: String, _ success: String, _ ms: Double) -> TelemetryEvent {
            TelemetryFixtures.event("tool_result", ["tool_name": .text(name), "success": .text(success), "duration_ms": .number(ms)])
        }
        let insights = AgentInsights([
            tool("Read", "true", 10), tool("Bash", "true", 4000), tool("Bash", "false", 2000),
            TelemetryFixtures.modelCall(session: "s", cost: 0.5), TelemetryFixtures.modelCall(session: "s", agent: "a", cost: 2),
        ]) { ["claude-code:s": "Lead", "claude-code:a": "Explore"][$0] }
        #expect(insights.tools.map(\.label) == ["Bash", "Read"])
        #expect(insights.tools.first?.value == 2)
        #expect(insights.tools.first?.failed == 1)
        #expect(insights.agents.map(\.label) == ["Lead › Explore", "Lead"])
        #expect(insights.models.map(\.cost) == [2.5])
        #expect(insights.slowest.first?.tool == "Bash")
        #expect(insights.stats.toolCalls == 3)
    }

    @Test func countsMCPToolsTogetherAndByServer() {
        func tool(_ name: String, _ parameters: String? = nil, success: String = "true") -> TelemetryEvent {
            var attributes: [String: TelemetryValue] = ["tool_name": .text(name), "success": .text(success)]
            attributes["tool_parameters"] = parameters.map { .text($0) }
            return TelemetryFixtures.event("tool_result", attributes)
        }
        let issues = #"{"mcp_server_name":"linear","mcp_tool_name":"list_issues"}"#
        let insights = AgentInsights([
            tool("Bash", #"{"bash_command":"ls"}"#), tool("mcp_tool", issues), tool("mcp_tool", issues, success: "false"),
            tool("mcp_tool", #"{"mcp_server_name":"github","mcp_tool_name":"list_issues"}"#),
            tool("mcp__docs__read__page"), tool("mcp_tool"), tool("mcp_tool", "not JSON"),
        ]) { _ in nil }
        #expect(insights.tools.map(\.label) == ["MCP", "Bash"])
        #expect(insights.tools.map(\.value) == [6, 1])
        let servers = insights.tools[0].parts
        #expect(insights.tools[1].parts.isEmpty)
        #expect(servers.map(\.label) == ["Unknown", "linear", "docs", "github"])
        #expect(servers.map(\.value) == [2, 2, 1, 1])
        #expect(servers.map(\.failed) == [0, 1, 0, 0])
        #expect(servers.map { $0.parts.map(\.label) } == [[], ["list_issues"], ["read__page"], ["list_issues"]])
        #expect(servers[1].parts.first?.value == 2)
        #expect(insights.stats.toolCalls == 7)

        let call = tool("mcp_tool", issues)
        #expect(call.title == "linear › list_issues")
        #expect(!EventSearch("linear issues").filter([call]) { _ in nil }.isEmpty)
    }

    @Test func keepsMCPInTheListWhenOtherToolsAreUsedMore() {
        func tool(_ name: String) -> TelemetryEvent { TelemetryFixtures.event("tool_result", ["tool_name": .text(name)]) }
        let others = (0 ..< 12).flatMap { [tool("Tool\($0)"), tool("Tool\($0)")] }
        let insights = AgentInsights(others + [tool("mcp__linear__get_issue")]) { _ in nil }
        #expect(insights.tools.count == AgentInsights.maxLines)
        #expect(insights.tools.last?.label == AgentInsights.mcp)
    }

    @MainActor @Test func showsMCPServersFromAnyPage() {
        let screen = AgentsScreen()
        screen.toggleMCP()
        #expect(screen.page == .insights && screen.showsMCP)
        screen.toggleMCP()
        #expect(screen.page == .insights && !screen.showsMCP)
        screen.toggleMCP()
        screen.page = .room
        screen.toggleMCP()
        #expect(screen.page == .insights && screen.showsMCP)
    }
}

@MainActor struct AgentTurnStateTests {
    private func send(_ kind: AgentEvent.Kind, activity: String? = nil, after seconds: Double, to model: AgentsModel) {
        model.receive(AgentEvent(
            source: .claudeCode, sessionID: "s", parentID: nil, kind: kind, cwd: nil, activity: activity, name: nil, agentType: nil,
            timestamp: Date().addingTimeInterval(seconds - 100)
        ))
    }

    @Test func aTurnFinishesUntilTheNextPrompt() throws {
        let model = AgentFixtures.model()
        send(.promptSubmitted, after: 0, to: model)
        let started = try #require(model.sessions["claude-code:s"])
        #expect(started.mood == .working)
        #expect(started.turnStartedAt != nil)
        send(.turnEnded, after: 10, to: model)
        #expect(model.sessions["claude-code:s"]?.mood == .finished)
        send(.promptSubmitted, after: 20, to: model)
        #expect(model.sessions["claude-code:s"]?.finishedAt == nil)
    }

    /// With nobody selected.
    @Test func theTranscriptStaysOnASessionWhileItWorks() {
        let model = AgentFixtures.model()
        let telemetry = AgentTelemetry()
        var seconds = 0.0
        func hook(_ kind: AgentEvent.Kind, _ session: String) {
            seconds += 1
            model.receive(AgentEvent(
                source: .claudeCode, sessionID: session, parentID: nil, kind: kind, cwd: nil, activity: nil, name: nil, agentType: nil,
                timestamp: TelemetryFixtures.start.addingTimeInterval(seconds)
            ))
        }
        func work(_ session: String) {
            seconds += 1
            telemetry.receive([TelemetryFixtures.modelCall(session: session, prompt: session, after: seconds)])
        }
        var followed: String? { model.followedSession(in: telemetry.sessions) }

        #expect(followed == nil)
        hook(.promptSubmitted, "a")
        #expect(followed == nil, "It has nothing to show yet")
        work("a")
        #expect(followed == "claude-code:a")
        hook(.promptSubmitted, "b")
        for session in ["b", "a", "b", "a"] {
            work(session)
            #expect(followed == "claude-code:b")
        }
        hook(.needsInput, "b")
        work("a")
        #expect(followed == "claude-code:b")
        hook(.turnEnded, "b")
        #expect(followed == "claude-code:a")
        work("a")
        hook(.turnEnded, "a")
        #expect(followed == "claude-code:a", "The last one to finish")
        work("unknown")
        #expect(followed == "claude-code:a")
    }

    @Test func passesEventsOn() {
        let model = AgentFixtures.model()
        var kinds: [AgentEvent.Kind] = []
        model.onEvent = { kinds.append($0.kind) }
        send(.promptSubmitted, after: 0, to: model)
        send(.needsInput, activity: "Asking", after: 1, to: model)
        #expect(kinds == [.promptSubmitted, .needsInput])
        #expect(model.waiting.map(\.sessionID) == ["s"])
    }
}
