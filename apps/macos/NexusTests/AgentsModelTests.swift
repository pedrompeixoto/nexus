import Foundation
import Synchronization
import Testing
@testable import Nexus

final class FakeBranchReader: BranchReading {
    private let branches: Mutex<[String: String]>
    private let calls = Mutex<[String]>([])

    init(_ branches: [String: String] = [:]) {
        self.branches = Mutex(branches)
    }

    var lookedUp: [String] { calls.withLock { $0 } }

    func set(_ branch: String?, for folder: String) {
        branches.withLock { $0[folder] = branch }
    }

    func branch(in folder: String) async -> String? {
        calls.withLock { $0.append(folder) }
        return branches.withLock { $0[folder] }
    }
}

final class FakeSessionList: AgentSessionListing {
    private let state: Mutex<(entries: [ClaudeSessionDirectory.Entry], running: Set<Int32>)>

    init(_ entries: [ClaudeSessionDirectory.Entry] = [], running: Set<Int32> = []) {
        state = Mutex((entries, running))
    }

    func stop(_ pid: Int32) { state.withLock { _ = $0.running.remove(pid) } }

    func entries() -> [ClaudeSessionDirectory.Entry] { state.withLock { $0.entries } }
    func isRunning(_ pid: Int32) -> Bool { state.withLock { $0.running.contains(pid) } }
}

@MainActor
struct AgentsModelTests {
    let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
    let recorder = AlertRecorder()
    let branches = FakeBranchReader([
        "/Users/example/Projects/orbit": "feature/per-102-show-prs",
        "/Users/example/Projects/atlas": "main",
    ])

    func makeModel(sessionList: (any AgentSessionListing)? = nil) -> AgentsModel {
        let clock = clock
        return AgentsModel(alerts: recorder, branches: branches, sessionList: sessionList, now: { clock.now })
    }

    func event(
        _ kind: AgentEvent.Kind, session: String = "s1", parent: String? = nil,
        cwd: String? = "/Users/example/Projects/orbit", activity: String? = nil, isReminder: Bool = false, name: String? = nil,
        agentType: String? = nil, after seconds: TimeInterval = 0
    ) -> AgentEvent {
        AgentEvent(
            source: .claudeCode, sessionID: session, parentID: parent, kind: kind, cwd: cwd,
            activity: activity, isReminder: isReminder, name: name, agentType: agentType,
            timestamp: clock.now.addingTimeInterval(seconds)
        )
    }

    func status(_ model: AgentsModel, _ id: String = "s1") -> AgentStatus? {
        model.sessions[AgentSession.key(.claudeCode, id)]?.status
    }

    @Test func findsTheBranchOfAFolderEnteredDuringALookup() async {
        let model = makeModel()
        model.receive(event(.started, session: "s1"))
        model.receive(event(.toolStarted, session: "s1", cwd: "/Users/example/Projects/atlas", after: 1))
        await model.settle()
        #expect(model.sessions["claude-code:s1"]?.branch == "main")
    }

    @Test func aNewSessionAppearsWithItsFolderAndBranch() async {
        let model = makeModel()
        model.receive(event(.started, name: "Refactor the parser"))
        await model.settle()
        let session = try! #require(model.sessions["claude-code:s1"])
        #expect(session.displayName == "Refactor the parser")
        #expect(session.folderName == "orbit")
        #expect(session.branch == "feature/per-102-show-prs")
        #expect(session.issue == IssueReference(id: "PER-102"))
        #expect(session.status == .idle)
        #expect(session.startedAt == clock.now)
    }

    @Test func statusFollowsTheSession() {
        let model = makeModel()
        model.receive(event(.started))
        #expect(status(model) == .idle)
        model.receive(event(.promptSubmitted, activity: "Thinking", after: 1))
        #expect(status(model) == .working)
        model.receive(event(.toolStarted, activity: "Running swift test", after: 2))
        #expect(status(model) == .working)
        #expect(model.sessions["claude-code:s1"]?.activity == "Running swift test")
        model.receive(event(.needsInput, activity: "Asking to use Bash: rm -rf build", after: 3))
        #expect(status(model) == .needsMe)
        model.receive(event(.toolFinished, activity: "Running rm -rf build", after: 4))
        #expect(status(model) == .working)
        model.receive(event(.turnEnded, after: 5))
        #expect(status(model) == .idle)
        #expect(model.sessions["claude-code:s1"]?.activity == "Running rm -rf build")
        model.receive(event(.ended, after: 6))
        #expect(status(model) == .ended)
        #expect(model.sessions["claude-code:s1"]?.endedAt == clock.now.addingTimeInterval(6))
        #expect(model.sessions["claude-code:s1"]?.updatedAt == clock.now.addingTimeInterval(6))
    }

    @Test func anEndedSessionIgnoresLateEventsButComesBackWhenResumed() {
        let model = makeModel()
        model.receive(event(.ended))
        model.receive(event(.toolFinished, after: 1))
        #expect(status(model) == .ended)
        model.receive(event(.started, after: 2))
        #expect(status(model) == .idle)
        #expect(model.sessions["claude-code:s1"]?.endedAt == nil)
    }

    @Test func subagentsNestUnderTheirSession() {
        let model = makeModel()
        model.receive(event(.started, session: "lead", agentType: "team-lead"))
        model.receive(event(.started, session: "w1", parent: "lead", agentType: "general-purpose", after: 1))
        model.receive(event(.started, session: "w2", parent: "lead", cwd: "/Users/example/Projects/atlas", agentType: "Explore", after: 2))
        model.receive(event(.started, session: "other", after: 3))

        let rows = model.rows
        #expect(rows.map(\.session.sessionID) == ["other", "lead", "w2", "w1"])
        #expect(rows.map(\.isChild) == [false, false, true, true])
        #expect(rows[2].session.parentID == "claude-code:lead")
        #expect(status(model, "w1") == .working)
        #expect(model.sessions["claude-code:w1"]?.displayName == "general-purpose")

        let explore = try! #require(rows.first { $0.id == "claude-code:w2" })
        #expect(explore.showsFolder)
        let worker = try! #require(rows.first { $0.id == "claude-code:w1" })
        #expect(!worker.showsFolder)
    }

    @Test func aSubagentEventForAnUnknownSessionAddsTheSession() {
        let model = makeModel()
        model.receive(event(.toolStarted, session: "w1", parent: "lead", activity: "Reading README.md"))
        #expect(status(model, "lead") == .working)
        #expect(model.rows.map(\.id) == ["claude-code:lead", "claude-code:w1"])
    }

    @Test func endingASessionEndsItsSubagents() {
        let model = makeModel()
        model.receive(event(.started, session: "lead"))
        model.receive(event(.started, session: "w1", parent: "lead"))
        model.receive(event(.ended, session: "lead", after: 5))
        #expect(status(model, "w1") == .ended)
        #expect(model.activeRows.isEmpty)
        #expect(model.endedRows.map(\.id) == ["claude-code:lead", "claude-code:w1"])
    }

    @Test func needsMeSortsToTheTop() {
        let model = makeModel()
        model.receive(event(.promptSubmitted, session: "working", after: 3))
        model.receive(event(.turnEnded, session: "idle", after: 2))
        model.receive(event(.started, session: "waiting", after: 1))
        model.receive(event(.needsInput, session: "waiting", after: 4))
        model.receive(event(.ended, session: "done", after: 5))
        #expect(model.rows.map(\.session.sessionID) == ["waiting", "working", "idle", "done"])
        #expect(model.needsMeCount == 1)
    }

    @Test func aSessionWhoseSubagentNeedsMeSortsToTheTop() {
        let model = makeModel()
        model.receive(event(.started, session: "lead"))
        model.receive(event(.promptSubmitted, session: "busy", after: 1))
        model.receive(event(.started, session: "w1", parent: "lead", after: 2))
        model.receive(event(.started, session: "w2", parent: "lead", after: 3))
        model.receive(event(.needsInput, session: "w1", parent: "lead", after: 4))
        #expect(model.rows.map(\.session.sessionID) == ["lead", "w1", "w2", "busy"])
    }

    @Test func alertsOnceWhenAnAgentStartsWaitingForMe() async {
        let model = makeModel()
        model.receive(event(.promptSubmitted, name: "Fix the build"))
        await model.settle()
        model.receive(event(.needsInput, activity: "Asking to use Bash: make", after: 1))
        model.receive(event(.needsInput, activity: "Claude needs your permission to use Bash", after: 2))
        await model.settle()
        #expect(recorder.alerts.count == 1)
        let alert = try! #require(recorder.alerts.first)
        #expect(alert.title == "Fix the build needs you")
        #expect(alert.subtitle == "orbit · feature/per-102-show-prs")
        #expect(alert.body == "Asking to use Bash: make")
        #expect(alert.spokenText == "Fix the build needs you")
        #expect(AgentsModel.sessionKey(fromAlertURL: alert.url) == "claude-code:s1")

        model.receive(event(.toolFinished, after: 3))
        model.receive(event(.needsInput, after: 4))
        await model.settle()
        #expect(recorder.alerts.count == 2)
    }

    @Test func alertsWhenAnAgentFinishesItsTurn() async {
        let model = makeModel()
        model.receive(event(.promptSubmitted, name: "Fix the build"))
        await model.settle()
        model.receive(event(.toolStarted, after: 1))
        model.receive(event(.turnEnded, after: 125))
        // The reminder that its prompt is still empty.
        model.receive(event(.turnEnded, isReminder: true, after: 185))
        await model.settle()
        #expect(recorder.alerts.count == 1)
        let alert = try! #require(recorder.alerts.first)
        #expect(alert.title == "Fix the build finished")
        #expect(alert.subtitle == "orbit · feature/per-102-show-prs")
        #expect(alert.body == "Worked for 2:05. Ready for your next prompt.")
        #expect(alert.spokenText == "Fix the build finished")
        #expect(AgentsModel.sessionKey(fromAlertURL: alert.url) == "claude-code:s1")

        model.receive(event(.promptSubmitted, after: 200))
        model.receive(event(.turnEnded, after: 210))
        await model.settle()
        #expect(recorder.alerts.count == 2)
    }

    @Test func doesntAlertForATurnThatWasInterruptedOrFailed() async {
        let model = makeModel()
        model.receive(event(.started))
        model.receive(event(.promptSubmitted, after: 1))
        model.receive(event(.turnEnded, activity: "Interrupted", after: 2))
        model.receive(event(.turnEnded, isReminder: true, after: 62))
        model.receive(event(.promptSubmitted, after: 70))
        model.receive(event(.turnEnded, activity: "Stopped: rate_limit", after: 71))
        model.receive(event(.ended, after: 72))
        await model.settle()
        #expect(recorder.alerts.isEmpty)
    }

    @Test func alertsOnlyOnceTheSubagentsAreDoneToo() async {
        let model = makeModel()
        model.receive(event(.promptSubmitted))
        model.receive(event(.started, session: "w1", parent: "s1", after: 1))
        model.receive(event(.turnEnded, after: 2))
        model.receive(event(.ended, session: "w1", parent: "s1", after: 3))
        await model.settle()
        #expect(recorder.alerts.isEmpty)
        // It answers with what the subagent found, without using a tool first.
        model.receive(event(.turnEnded, after: 4))
        await model.settle()
        #expect(recorder.alerts.count == 1)
    }

    @Test func aSubagentLeftFromAnEarlierTurnDoesntHoldBackTheAlert() async {
        let model = makeModel()
        model.receive(event(.promptSubmitted))
        model.receive(event(.started, session: "w1", parent: "s1", after: 1))
        model.receive(event(.turnEnded, activity: "Interrupted", after: 2))
        model.receive(event(.promptSubmitted, after: 3))
        model.receive(event(.turnEnded, after: 4))
        await model.settle()
        #expect(recorder.alerts.count == 1)
    }

    @Test func aSessionThatAlertsItsOwnWayOnlySaysWhenItNeedsMe() async {
        let model = makeModel()
        model.alertsWhenFinished = { $0.sessionID != "babysitter" }
        model.receive(event(.promptSubmitted, session: "babysitter", name: "Babysit"))
        model.receive(event(.turnEnded, session: "babysitter", after: 1))
        model.receive(event(.needsInput, session: "babysitter", after: 2))
        await model.settle()
        #expect(recorder.alerts.map(\.title) == ["Babysit needs you"])
    }

    @Test func keepsWhatAnAgentAskedForWhenTheNotificationFollows() {
        let model = makeModel()
        model.receive(event(.needsInput, activity: "Asking to use Bash: rm -rf build"))
        model.receive(event(.needsInput, activity: "Claude needs your permission to use Bash", isReminder: true, after: 1))
        #expect(model.sessions["claude-code:s1"]?.activity == "Asking to use Bash: rm -rf build")
        // A new request replaces it, even with nothing in between.
        model.receive(event(.needsInput, activity: "Asking to use Bash: make", after: 2))
        #expect(model.sessions["claude-code:s1"]?.activity == "Asking to use Bash: make")
    }

    @Test func alertsGoThroughTheNotifierInTheChosenStyle() async {
        let settings = AlertSettings(store: MemoryStore())
        settings.style = .speak
        let center = FakeBannerCenter()
        let speaker = FakeSpeaker()
        let notifier = Notifier(settings: settings, center: center, speaker: speaker, beep: {})
        let model = AgentsModel(alerts: notifier, branches: branches, sessionList: nil)
        model.receive(event(.needsInput, name: "Fix the build"))
        await model.settle()
        #expect(center.posts.map(\.alert.title) == ["Fix the build needs you"])
        #expect(center.posts.map(\.withSound) == [false])
        #expect(speaker.spoken == ["Fix the build needs you"])
    }

    @Test func endedSessionsDisappearAfterAnHour() {
        let model = makeModel()
        model.receive(event(.started, session: "lead"))
        model.receive(event(.started, session: "w1", parent: "lead"))
        model.receive(event(.ended, session: "w1", parent: "lead"))
        model.receive(event(.ended, session: "old"))
        model.receive(event(.started, session: "live"))
        model.selection = "claude-code:old"

        clock.now = clock.now.addingTimeInterval(59 * 60)
        model.prune()
        #expect(model.sessions.count == 4)

        clock.now = clock.now.addingTimeInterval(60)
        model.prune()
        #expect(Set(model.sessions.keys) == ["claude-code:lead", "claude-code:live"])
        #expect(model.selection == nil)
    }

    @Test func prunesASessionsSubagentsWithIt() {
        let model = makeModel()
        model.receive(event(.started, session: "lead"))
        model.receive(event(.started, session: "w1", parent: "lead"))
        model.receive(event(.ended, session: "lead"))
        clock.now = clock.now.addingTimeInterval(AgentsModel.endedLifetime)
        model.prune()
        #expect(model.sessions.isEmpty)
    }

    @Test func readsTheBranchAgainWhenATurnEnds() async {
        let model = makeModel()
        model.receive(event(.started))
        await model.settle()
        branches.set("feature/per-105-agents", for: "/Users/example/Projects/orbit")
        model.receive(event(.toolStarted, after: 1))
        await model.settle()
        #expect(model.sessions["claude-code:s1"]?.branch == "feature/per-102-show-prs")
        model.receive(event(.turnEnded, after: 2))
        await model.settle()
        #expect(model.sessions["claude-code:s1"]?.issue?.id == "PER-105")
    }

    @Test func seedsRunningSessionsAndFillsInNames() async {
        let list = FakeSessionList([
            .init(pid: 101, sessionId: "seeded", cwd: "/Users/example/Projects/atlas", name: "Tidy the README", status: "busy", startedAt: 1_799_999_000_000),
            .init(pid: 102, sessionId: "gone", cwd: "/Users/example/Projects/atlas", name: "Old", status: "idle", startedAt: nil),
            .init(pid: 103, sessionId: "named-later", cwd: nil, name: "Plan the release", status: "idle", startedAt: nil),
        ], running: [101])
        let model = makeModel(sessionList: list)
        model.seedFromSessionList()
        await model.settle()
        let seeded = try! #require(model.sessions["claude-code:seeded"])
        #expect(seeded.status == .working)
        #expect(seeded.name == "Tidy the README")
        #expect(seeded.branch == "main")
        #expect(seeded.startedAt == Date(timeIntervalSince1970: 1_799_999_000))
        #expect(model.sessions["claude-code:gone"] == nil)
        #expect(model.sessions["claude-code:named-later"] == nil)

        model.receive(event(.started, session: "named-later"))
        await model.settle()
        #expect(model.sessions["claude-code:named-later"]?.name == "Plan the release")
        #expect(model.sessions["claude-code:named-later"]?.pid == 103)
    }

    @Test func endsSessionsWhoseProcessExited() async {
        let list = FakeSessionList([.init(pid: 101, sessionId: "s1", cwd: nil, name: nil, status: "busy", startedAt: nil)], running: [101])
        let model = makeModel(sessionList: list)
        model.receive(event(.promptSubmitted))
        await model.settle()
        model.housekeeping()
        #expect(status(model) == .working)
        list.stop(101)
        model.housekeeping()
        #expect(status(model) == .ended)
    }

    @Test func movesTheSelectionThroughTheRows() {
        let model = makeModel()
        model.receive(event(.started, session: "a", after: 2))
        model.receive(event(.started, session: "b", after: 1))
        model.moveSelection(by: 1)
        #expect(model.selection == "claude-code:a")
        model.moveSelection(by: 1)
        #expect(model.selection == "claude-code:b")
        model.moveSelection(by: 1)
        #expect(model.selection == "claude-code:b")
        model.selectFirst()
        #expect(model.selectedSession?.sessionID == "a")
        model.selectLast()
        #expect(model.selectedSession?.sessionID == "b")
    }
}

struct IssueReferenceTests {
    @Test(arguments: [
        ("feature/per-102-show-prs", "PER-102"),
        ("PER-7", "PER-7"),
        ("task/eng-1234", "ENG-1234"),
        ("bugfix/ABC-12_fix", "ABC-12"),
        ("fix-per-105-agents", "PER-105"),
    ])
    func findsTheIssueID(branch: String, id: String) {
        #expect(IssueReference.find(inBranch: branch)?.id == id)
    }

    @Test(arguments: ["main", "feature/agents-view", "release/2026.12", "per105", "v1-2x"])
    func ignoresBranchesWithoutAnIssueID(branch: String) {
        #expect(IssueReference.find(inBranch: branch) == nil)
    }

    @Test func linksToTheIssueInTheWorkspace() {
        let issue = IssueReference(id: "PER-102")
        #expect(issue.url(workspace: "acme")?.absoluteString == "https://linear.app/acme/issue/PER-102")
        #expect(issue.url(workspace: "") == nil)
    }
}

@MainActor
struct AgentPreferencesTests {
    @Test(arguments: [
        ("acme", "acme"),
        ("  Acme-Labs ", "acme-labs"),
        ("https://linear.app/acme/issue/PER-1/title", "acme"),
        ("linear.app/acme", "acme"),
        ("", ""),
    ])
    func readsTheWorkspaceSlug(input: String, slug: String) {
        #expect(AgentPreferences.workspaceSlug(from: input) == slug)
    }

    @Test(arguments: ["acme corp", "acme!", "https://example.com/acme/x y"])
    func rejectsInvalidWorkspaces(input: String) {
        #expect(AgentPreferences.workspaceSlug(from: input) == nil)
    }

    @Test func keepsTheLastValidWorkspace() {
        let store = MemoryStore()
        let preferences = AgentPreferences(store: store)
        preferences.linearWorkspaceInput = "https://linear.app/acme/issue/PER-1"
        #expect(preferences.linearWorkspace == "acme")
        preferences.linearWorkspaceInput = "acme corp"
        #expect(!preferences.isWorkspaceInputValid)
        #expect(preferences.linearWorkspace == "acme")
        #expect(AgentPreferences(store: store).linearWorkspace == "acme")
        #expect(preferences.issueURL(IssueReference(id: "PER-2"))?.absoluteString == "https://linear.app/acme/issue/PER-2")
    }
}

struct ClaudeSessionDirectoryTests {
    @Test func readsEntriesAndSkipsBadFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"pid":4242,"sessionId":"abc-123","cwd":"/Users/example/x","name":"Draft notes","status":"idle","startedAt":1799999000000,"extra":[1]}"#.utf8)
            .write(to: folder.appendingPathComponent("4242.json"))
        try Data("not json".utf8).write(to: folder.appendingPathComponent("1.json"))
        try Data(#"{"pid":7,"sessionId":"bad id"}"#.utf8).write(to: folder.appendingPathComponent("7.json"))
        try Data(repeating: 0x20, count: ClaudeSessionDirectory.maxFileBytes + 1).write(to: folder.appendingPathComponent("8.json"))

        let entries = ClaudeSessionDirectory(folder: folder).entries()
        #expect(entries == [.init(pid: 4242, sessionId: "abc-123", cwd: "/Users/example/x", name: "Draft notes", status: "idle", startedAt: 1_799_999_000_000)])
        #expect(ClaudeSessionDirectory(folder: folder.appendingPathComponent("missing")).entries().isEmpty)
        #expect(ClaudeSessionDirectory(folder: folder).isRunning(getpid()))
    }
}

struct GitBranchReaderTests {
    @Test func readsTheCurrentBranchWithGit() async throws {
        let runner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("feature/per-105-agents\n".utf8))))
        let reader = GitBranchReader(runner: runner)
        let folder = FileManager.default.temporaryDirectory.path(percentEncoded: false)
        #expect(await reader.branch(in: folder) == "feature/per-105-agents")
        let call = try #require(runner.recordedCalls.first)
        #expect(call.executable.path == "/usr/bin/git")
        #expect(call.arguments == ["-C", folder, "-c", "core.fsmonitor=false", "branch", "--show-current"])
    }

    @Test func noBranchForADetachedHeadAFailureOrAMissingFolder() async {
        let folder = FileManager.default.temporaryDirectory.path(percentEncoded: false)
        #expect(await GitBranchReader(runner: FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("\n".utf8))))).branch(in: folder) == nil)
        #expect(await GitBranchReader(runner: FakeProcessRunner(.success(ProcessResult(exitCode: 128, standardOutput: Data())))).branch(in: folder) == nil)
        let runner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("main".utf8))))
        #expect(await GitBranchReader(runner: runner).branch(in: "/Users/example/does-not-exist") == nil)
        #expect(await GitBranchReader(runner: runner).branch(in: "relative") == nil)
        #expect(runner.recordedCalls.isEmpty)
    }

    @Test func givesUpOnAGitThatHangs() async {
        let reader = GitBranchReader(runner: HangingProcessRunner(), timeout: .milliseconds(50))
        #expect(await reader.branch(in: FileManager.default.temporaryDirectory.path(percentEncoded: false)) == nil)
    }
}

/// Nexus reads connections in parallel, so a session's events can finish
/// reading out of order. The newest event the agent sent must win.
@MainActor
struct AgentEventOrderTests {
    let key = AgentSession.key(.claudeCode, "sess-1")

    func waitFor(_ model: AgentsModel, until done: (AgentSession?) -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(15)
        while !done(model.sessions[key]), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func event(_ kind: AgentEvent.Kind, activity: String? = nil) -> AgentEvent {
        AgentEvent(source: .claudeCode, sessionID: "sess-1", kind: kind, cwd: "/tmp/orbit", activity: activity, timestamp: Date())
    }

    @Test func ignoresAnEventThatArrivedBeforeTheSessionsNewest() {
        let model = AgentsModel(alerts: AlertRecorder(), branches: FakeBranchReader(), sessionList: nil)
        model.receive(event(.needsInput, activity: "Asking to use Bash: rm -rf build"), arrival: 41)
        model.receive(event(.toolStarted, activity: "Reading file38.swift"), arrival: 40)
        #expect(model.sessions[key]?.status == .needsMe)
        #expect(model.sessions[key]?.activity == "Asking to use Bash: rm -rf build")

        model.receive(event(.turnEnded), arrival: 42)
        #expect(model.sessions[key]?.status == .idle)
    }

    @Test func appliesEventsWithoutAnArrivalInTheOrderReceived() {
        let model = AgentsModel(alerts: AlertRecorder(), branches: FakeBranchReader(), sessionList: nil)
        model.receive(event(.needsInput, activity: "Asking to use Bash"))
        model.receive(event(.toolStarted, activity: "Reading file38.swift"))
        #expect(model.sessions[key]?.status == .working)
    }

    @Test func anOlderEventThatFinishesArrivingLastDoesNotReplaceANewerOne() async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("agents.sock")
        let model = AgentsModel(alerts: AlertRecorder(), branches: FakeBranchReader(), sessionList: nil)
        model.startListening(at: url)
        defer { model.stopListening() }

        // The agent sends the tool event first and the permission request
        // after it, but the tool event's connection is the last to finish.
        let older = try connectClient(to: url)
        defer { close(older) }
        writeAll(claudeMessage(claudePayload("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/tmp/file38.swift"]])), to: older)
        try sendRaw(claudeMessage(claudePayload("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "rm -rf build"]])), to: url)
        await waitFor(model) { $0?.status == .needsMe }
        #expect(model.sessions[key]?.status == .needsMe)

        shutdown(older, SHUT_WR)
        // Time for the older event to be read and, before the fix, applied.
        try await Task.sleep(for: .seconds(1))
        #expect(model.sessions[key]?.status == .needsMe)
        #expect(model.sessions[key]?.activity == "Asking to use Bash: rm -rf build")
    }
}
