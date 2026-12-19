import Foundation
import Testing
@testable import Nexus

/// Runs real Git against repositories in a temp folder, without Terminal and
/// with a script in place of `claude` that writes down how it was run and runs
/// the hooks from its settings.
/// One at a time, because many at once keep a small CI runner from the tests
/// that measure time.
@MainActor
@Suite(.serialized)
struct ReviewsModelTests {
    private let fixture: GitFixture
    private let store = MemoryStore()
    private let terminals = TerminalSettings.fake(installed: TerminalApp.supported)
    private let recorder = AlertRecorder()
    private let sessions = Sessions()
    private let pr = PullRequest(
        id: "pr", number: 7, title: "Add b", url: URL(string: "https://github.com/acme/app/pull/7")!, repository: "acme/app",
        author: "someone", isDraft: false, updatedAt: Date(timeIntervalSince1970: 1)
    )

    /// In place of Terminal.
    @MainActor private final class Sessions {
        var processes: [Process] = []
        var scripts: [String] = []
        var openedIn: [TerminalApp] = []
        var shown: [TerminalApp] = []
        var opens = true
        var status: AgentStatus?
        var time = Date(timeIntervalSince1970: 1000)

        func open(_ script: URL, in terminal: TerminalApp, environment: [String: String]) {
            scripts.append((try? String(contentsOf: script, encoding: .utf8)) ?? "")
            openedIn.append(terminal)
            guard opens else { return }
            let process = Process()
            process.executableURL = script
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            processes.append(process)
        }

        isolated deinit { for process in processes where process.isRunning { process.terminate() } }
    }

    private var root: URL { fixture.root }
    private var clone: URL { fixture.clone }
    private var remote: URL { fixture.remote }
    private var environment: [String: String] { fixture.environment }
    private var reviewsRoot: URL { root.appendingPathComponent("reviews") }
    private var hookRan: URL { root.appendingPathComponent("hook-ran") }

    private static let template = GitFixture.template("nexus-reviews-template") { fixture in
        let clone = fixture.clone
        try fixture.write("one", to: clone.appendingPathComponent("a.txt"))
        try fixture.write("The clone's skill", to: clone.appendingPathComponent(".claude/skills/review/SKILL.md"))
        try fixture.git(["add", "."], in: clone)
        try fixture.git(["commit", "-qm", "One"], in: clone)
        try fixture.git(["push", "-q", "origin", "HEAD:main"], in: clone)

        // The pull request, which also changes the skill and adds a Git hook.
        let fork = fixture.root.appendingPathComponent("fork")
        try fixture.git(["clone", "-q", fixture.remote.path, fork.path], in: fixture.root)
        try fixture.write("two", to: fork.appendingPathComponent("b.txt"))
        try fixture.write("The pull request's skill", to: fork.appendingPathComponent(".claude/skills/review/SKILL.md"))
        let hook = fork.appendingPathComponent(".githooks/post-checkout")
        try fixture.write("#!/bin/sh\ntouch \"$HOME/hook-ran\"\n", to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try fixture.git(["add", "."], in: fork)
        try fixture.git(["commit", "-qm", "Two"], in: fork)
        try fixture.git(["push", "-q", "origin", "HEAD:refs/pull/7/head"], in: fork)

        // What the user has going on in their clone.
        try fixture.git(["config", "core.hooksPath", ".githooks"], in: clone)
        try fixture.git(["checkout", "-q", "-b", "mine"], in: clone)
        try fixture.write("changed", to: clone.appendingPathComponent("a.txt"))
        try fixture.write("new", to: clone.appendingPathComponent("untracked.txt"))
    }

    init() async throws {
        fixture = try await GitFixture.copy(of: Self.template, name: "nexus-reviews")
    }

    // MARK: Reviewing

    @Test func reviewsTheLatestCommitInItsOwnWorktree() async throws {
        try installClaude()
        let latest = try git("rev-parse", "refs/pull/7/head", in: remote)
        let before = try cloneState()
        let model = model()
        model.start(pr)
        #expect(model["pr"]?.status == .preparing)
        try await untilDone(model)

        let review = try #require(model["pr"])
        #expect(review.status == .ready)
        #expect(review.target.headSHA == latest)
        #expect(review.canOpenSession)
        #expect(model.notice == nil)
        let folder = try #require(review.worktree)
        #expect(try recorded("pwd", review) == folder)
        #expect(try recorded("head", review) == latest)
        #expect(try recorded("prompt", review) == "/repo:review 7")
        // The branch, index, changes and refs are as they were.
        #expect(try cloneState() == before)
        #expect(model.clones.paths == ["acme/app": clone.path])
    }

    @Test func alertsWhenTheReviewIsReady() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        try await untilDone(model)
        #expect(recorder.alerts.count == 1)
        let alert = try #require(recorder.alerts.first)
        #expect(alert.title == "Review ready")
        #expect(alert.subtitle == "acme/app #7")
        #expect(alert.spokenText == "The review of app number 7 is ready")
        #expect(ReviewAlerts.pullRequest(fromAlertURL: alert.url) == "pr")
        #expect(AgentsModel.sessionKey(fromAlertURL: alert.url) == nil)
    }

    @Test func writesAReplyForEachFinding() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        try await untilDone(first)
        let finding = try #require(first["pr"]?.findings?.first)
        #expect(first["pr"]?.findings?.count == 1)
        #expect(finding.location == "b.txt:1")
        #expect(finding.severity == .important)
        #expect(finding.reply == "Say three.")
        #expect(finding.status == .draft)
        // An edit is kept between launches.
        let run = try #require(first["pr"]?.runID)
        first.update(finding.id, of: "pr", run: run) { $0.reply = "Say four." }
        #expect(model()["pr"]?.findings?.first?.reply == "Say four.")
        // One for a review that's gone changes nothing.
        first.update(finding.id, of: "pr", run: UUID()) { $0.reply = "Say five." }
        #expect(first["pr"]?.findings?.first?.reply == "Say four.")
    }

    @Test(arguments: ["exit 1", "echo nothing to see"])
    func withoutDraftsTheReviewIsStillReady(drafting: String) async throws {
        try installClaude(drafting: drafting)
        let model = model()
        model.start(pr)
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
        #expect(model["pr"]?.findings?.map(\.reply) == ["Findings"])
        #expect(recorder.alerts.count == 1)
    }

    @Test func aPostCutOffByQuittingCanBePostedAgainWithAWarning() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        try await untilDone(first)
        let review = try #require(first["pr"])
        first.update(try #require(review.findings?.first?.id), of: "pr", run: review.runID) { $0.status = .posting }
        let finding = try #require(model()["pr"]?.findings?.first)
        #expect(finding.status == .draft)
        #expect(finding.postError != nil)
    }

    @Test func anAlertFindsItsPullRequestWhateverItsID() {
        let id = "PR_kw+/D=&x y"
        #expect(ReviewAlerts.pullRequest(fromAlertURL: ReviewAlerts.url(for: id)) == id)
        #expect(ReviewAlerts.pullRequest(fromAlertURL: AgentsModel.alertURL(for: id)) == nil)
    }

    @Test func makingTheWorktreeRunsNoGitHookAndTheClonesSkillIsUsed() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        try await untilDone(model)
        let review = try #require(model["pr"])
        #expect(!FileManager.default.fileExists(atPath: hookRan.path))
        let arguments = try recorded("arguments", review).split(separator: "\n").map(String.init)
        let plugin = try #require(arguments.firstIndex(of: "--plugin-dir").map { arguments[$0 + 1] })
        let skill = try String(contentsOfFile: "\(plugin)/skills/review/SKILL.md", encoding: .utf8)
        #expect(skill == "The clone's skill")

        // The hook does run in a checkout that allows it.
        try git("fetch", "-q", "origin", "refs/pull/7/head", in: clone)
        let allowed = root.appendingPathComponent("with-hooks")
        try git("worktree", "add", "-q", "--detach", allowed.path, "FETCH_HEAD", in: clone)
        try git("checkout", "-q", "--detach", "HEAD", in: allowed)
        #expect(FileManager.default.fileExists(atPath: hookRan.path))
    }

    @Test func aReviewWhoseSubagentsStillRunIsntReady() async throws {
        try installClaude(then: "\(Self.stop(waiting: true)); while [ ! -f \"$out/go\" ]; do sleep 0.05; done; \(Self.stop()); exec sleep 600")
        let model = model()
        model.start(pr)
        try await until { self.file("last-turn.json", model) != nil }
        model.tick()
        #expect(model["pr"]?.status == .reviewing)
        #expect(model.isReviewing(sessionID: try #require(model["pr"]?.sessionID)))
        try write("", to: folder(model).appendingPathComponent("go"))
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
        #expect(!model.isReviewing(sessionID: try #require(model["pr"]?.sessionID)))
    }

    @Test func closingTheSessionWhileItsSubagentsRunIsntTheEndOfTheReview() async throws {
        try installClaude(then: "\(Self.stop(waiting: true)); exit 0")
        let model = model()
        model.start(pr)
        try await untilDone(model)
        #expect(model["pr"]?.problem == .sessionEnded)
        #expect(model["pr"]?.fix == .openSession)
    }

    /// Such as when the user interrupted it with a question.
    @Test func aTurnThatDidntFinishTheReviewIsntReady() async throws {
        let unfinished = #"echo '{"structured_output":{"complete":false,"findings":[]}}'"#
        try installClaude(
            then: "\(Self.stop()); while [ ! -f \"$out/go\" ]; do sleep 0.05; done; hook UserPromptSubmit '{}'; \(Self.stop()); exec sleep 600",
            drafting: unfinished
        )
        let model = model()
        model.start(pr)
        try await until { model.tick(); return model["pr"]?.needsUser == true }
        await model.settle()
        model.tick()
        #expect(model["pr"]?.status == .reviewing)
        #expect(recorder.alerts.map(\.title) == ["Review needs you"])

        let go = try folder(model).appendingPathComponent("go")
        // Only the replies are drafted differently now; the session still runs.
        try installClaude()
        try write("", to: go)
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
        #expect(model["pr"]?.needsUser == nil)
        #expect(recorder.alerts.map(\.title) == ["Review needs you", "Review ready"])
    }

    @Test func anAPIErrorNeedsTheUser() async throws {
        try installClaude(then: #"hook StopFailure '{"last_assistant_message":"Credit balance is too low"}'; exec sleep 600"#)
        let model = model()
        model.start(pr)
        try await until { model.tick(); return model["pr"]?.needsUser == true }
        await model.settle()
        model.tick()
        await model.settle()
        #expect(model["pr"]?.status == .reviewing)
        #expect(recorder.alerts.map(\.body) == ["Credit balance is too low"])
    }

    @Test func aProcessThatGotTheSessionsIDLaterIsntStopped() async throws {
        try installClaude()
        sessions.opens = false
        let model = model()
        model.start(pr)
        await model.settle()
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["600"]
        try other.run()
        defer { other.terminate() }
        let pid = try folder(model).appendingPathComponent("pid")
        try write("\(other.processIdentifier)", to: pid)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: pid.path)
        model.remove("pr")
        await model.settle()
        #expect(other.isRunning)
    }

    @Test func saysWhenTheSessionNeedsTheUser() async throws {
        try installClaude(then: "exec sleep 600")
        let model = model()
        model.start(pr)
        try await waitForAgent(model)
        sessions.status = .needsMe
        model.tick()
        #expect(model["pr"]?.needsUser == true)
        sessions.status = .working
        model.tick()
        #expect(model["pr"]?.needsUser == nil)
    }

    @Test func aReviewRunsOnceAtATime() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        let run = model["pr"]?.runID
        model.start(pr)
        #expect(model["pr"]?.runID == run)
        try await untilDone(model)
        model.start(pr)
        #expect(model["pr"]?.runID != run)
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
        // The first review's worktree went with it.
        #expect(try worktreeCount() == 2)
    }

    @Test func stoppingAReviewEndsTheAgentAndRemovesItsWorktree() async throws {
        try installClaude(then: "exec sleep 600")
        let before = try cloneState()
        let model = model()
        model.start(pr)
        try await waitForAgent(model)
        #expect(model["pr"]?.status == .reviewing)
        let review = try #require(model["pr"])
        let process = try #require(review.process)

        model.remove("pr")
        #expect(model["pr"] == nil)
        await model.settle()
        #expect(!process.isRunning)
        #expect(!FileManager.default.fileExists(atPath: try #require(review.worktree)))
        #expect(try worktreeCount() == 1)
        #expect(try cloneState() == before)
    }

    @Test func stoppingWhilePreparingLeavesNothing() async throws {
        try installClaude()
        let before = try cloneState()
        let model = model()
        model.start(pr)
        model.remove("pr")
        await model.settle()
        #expect(model["pr"] == nil)
        #expect(try worktreeCount() == 1)
        #expect(try cloneState() == before)
        #expect(try runFolders().isEmpty)
    }

    @Test func aSessionClosedTooEarlyCanGoOn() async throws {
        try installClaude(then: "exit 0")
        let model = model()
        model.start(pr)
        try await untilDone(model)
        #expect(model["pr"]?.problem == .sessionEnded)
        #expect(model["pr"]?.fix == .openSession)
        #expect(model.notice?.problem == .sessionEnded)
        #expect(recorder.alerts.isEmpty)

        let sessionID = try #require(model["pr"]?.sessionID)
        try installClaude()
        model.openSession("pr")
        #expect(model.notice == nil)
        #expect(sessions.scripts.last?.contains("'--resume' '\(sessionID)'") == true)
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
    }

    /// Such as when the user doesn't trust the folder.
    @Test func aSessionThatNeverGotItsPromptStartsOver() async throws {
        try installClaude(starting: "exit 0")
        let model = model()
        model.start(pr)
        try await untilDone(model)
        #expect(model["pr"]?.problem == .sessionEnded)
        let first = model["pr"]?.sessionID
        try installClaude()
        model.openSession("pr")
        try await untilDone(model)
        #expect(model["pr"]?.status == .ready)
        #expect(model["pr"]?.sessionID != first)
        #expect(sessions.scripts.last?.contains("/repo:review 7") == true)
    }

    @Test func aTerminalThatDoesntOpenTheSessionFailsTheReview() async throws {
        try installClaude()
        sessions.opens = false
        let model = model()
        model.start(pr)
        await model.settle()
        model.tick()
        #expect(model["pr"]?.status == .reviewing)
        sessions.time += ReviewsModel.openTimeout + 1
        model.tick()
        guard case .couldNotStart = model["pr"]?.problem else {
            Issue.record("\(String(describing: model["pr"]?.status))")
            return
        }
        // So it can't start later, with nobody following it.
        #expect(file("review.command", model) == nil)
    }

    // MARK: What's missing

    @Test func aMissingClaudeSaysHowToInstallIt() {
        let model = model()
        model.start(pr)
        #expect(model["pr"]?.problem == .claudeMissing)
        #expect(model.notice?.problem.fix == .installClaude)
    }

    @Test func theFirstReviewAsksForTheFolderAndRemembersIt() async throws {
        try installClaude()
        var asked: [String] = []
        // A folder inside the clone works too.
        try write("", to: clone.appendingPathComponent("sub/file"))
        let first = model(folder: nil, choose: { repository in
            asked.append(repository)
            return clone.appendingPathComponent("sub")
        })
        first.start(pr)
        first.start(pr)
        // Until the folder is chosen and the session opened.
        await first.settle()
        try await untilDone(first)
        #expect(first["pr"]?.status == .ready)

        let second = model(folder: nil, choose: { asked.append($0); return nil })
        second.start(pr)
        try await untilDone(second)
        #expect(second["pr"]?.status == .ready)
        #expect(asked == ["acme/app"])
    }

    @Test func choosingNoFolderStartsNothing() async throws {
        try installClaude()
        let model = model(folder: nil)
        model.start(pr)
        await model.settle()
        #expect(model["pr"] == nil)
        #expect(model.notice == nil)
    }

    @Test func aFolderThatIsGoneOrWrongAsksForAnother() async throws {
        try installClaude()
        let gone = model(folder: root.appendingPathComponent("gone"))
        gone.start(pr)
        await gone.settle()
        #expect(gone["pr"]?.problem == .folderMissing(path: root.appendingPathComponent("gone").path))
        #expect(gone["pr"]?.fix == .chooseFolder)

        let plain = model(folder: root.appendingPathComponent("bin"))
        plain.start(pr)
        await plain.settle()
        #expect(plain["pr"]?.problem == .notARepository(path: root.appendingPathComponent("bin").path))

        try git("remote", "set-url", "origin", "https://github.com/acme/other.git", in: clone)
        let other = model()
        other.start(pr)
        await other.settle()
        #expect(other["pr"]?.problem == .notAClone(path: clone.path))
    }

    @Test func aPullRequestThatCantBeFetchedCanBeRetried() async throws {
        try installClaude()
        try git("update-ref", "-d", "refs/pull/7/head", in: remote)
        let model = model()
        model.start(pr)
        await model.settle()
        guard case .fetchFailed = model["pr"]?.problem else {
            Issue.record("\(String(describing: model["pr"]?.status))")
            return
        }
        #expect(model["pr"]?.fix == .retry)
        #expect(try worktreeCount() == 1)
    }

    // MARK: Afterwards

    @Test func openingTheSessionShowsItUntilItWasClosed() async throws {
        try installClaude()
        terminals.current = .ghostty
        let model = model()
        model.start(pr)
        try await untilDone(model)
        // The session stays open after the review, also when another terminal is chosen.
        terminals.current = .iTerm
        model.openSession("pr")
        #expect(sessions.shown == [.ghostty])
        #expect(sessions.openedIn == [.ghostty])

        let review = try #require(model["pr"])
        review.process?.signal(SIGKILL)
        try await until { review.process?.isRunning != true }
        model.openSession("pr")
        #expect(sessions.openedIn == [.ghostty, .iTerm])
        #expect(model["pr"]?.status == .ready)
        #expect(model["pr"]?.findings == review.findings)
        let script = try #require(sessions.scripts.last)
        #expect(script.contains("'--resume' '\(try #require(review.sessionID))'"))
        #expect(script.contains("cd '\(try #require(review.worktree))'"))
        model.remove("pr")
        await model.settle()
    }

    @Test func removingAFinishedReviewClosesItsSession() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        try await untilDone(model)
        let process = try #require(model["pr"]?.process)
        #expect(process.isRunning)
        model.remove("pr")
        await model.settle()
        #expect(!process.isRunning)
        #expect(try runFolders().isEmpty)
    }

    @Test func reviewsAreKeptBetweenLaunches() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        try await untilDone(first)
        #expect(model()["pr"] == first["pr"])
    }

    @Test func theSessionGoesOnWhenNexusQuits() async throws {
        try installClaude(then: "while [ ! -f \"$out/go\" ]; do sleep 0.05; done; \(Self.stop()); exec sleep 600")
        let first = model()
        first.start(pr)
        try await waitForAgent(first)
        first.stopForQuit()
        await first.settle()

        let next = model()
        #expect(next["pr"]?.status == .reviewing)
        try write("", to: folder(next).appendingPathComponent("go"))
        try await untilDone(next)
        #expect(next["pr"]?.status == .ready)
        next.remove("pr")
        await next.settle()
        #expect(try worktreeCount() == 1)
        #expect(try runFolders().isEmpty)
    }

    /// Also when the session was closed meanwhile, so there's nothing left to wait for.
    @Test func quittingWhileDraftingDraftsAgain() async throws {
        try installClaude(then: Self.stop(), drafting: "touch \"$(dirname \"$PWD\")/drafting\"; exec sleep 600")
        let first = model()
        first.start(pr)
        try await until { first.tick(); return self.file("drafting", first) != nil && first["pr"]?.openedAt == nil }
        first.stopForQuit()
        await first.settle()
        #expect(first["pr"]?.status == .reviewing)

        try installClaude()
        let next = model()
        try await untilDone(next)
        #expect(next["pr"]?.findings?.map(\.reply) == ["Say three."])
    }

    /// Nexus ran it itself then, and it ended when Nexus did.
    @Test func aReviewFromBeforeTheyRanInATerminalCanBeOpened() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        try await untilDone(first)
        var old = try #require(first["pr"])
        old.process?.signal(SIGKILL)
        (old.status, old.terminal, old.openedAt, old.process) = (.reviewing, nil, nil, nil)
        try JSONEncoder().encode([old]).write(to: reviewsRoot.appendingPathComponent("reviews.json"))

        let next = model()
        #expect(next["pr"]?.problem == .interrupted)
        next.openSession("pr")
        #expect(sessions.scripts.last?.contains("'--resume' '\(try #require(old.sessionID))'") == true)
        next.remove("pr")
        await next.settle()
    }

    // MARK: - Helpers

    private func model() -> ReviewsModel { model(folder: clone) }

    private func model(folder: URL?, choose: @escaping @MainActor (String) -> URL? = { _ in nil }) -> ReviewsModel {
        if let folder {
            store.set(try? JSONEncoder().encode(["acme/app": folder.path]), forKey: CloneFolders.key)
        }
        return ReviewsModel(
            root: reviewsRoot, clones: CloneFolders(store: store, chooseFolder: { repository, _ in choose(repository) }), terminals: terminals, alerts: recorder,
            sessionStatus: { [sessions] _ in sessions.status }, environment: environment, fallbackDirectories: [],
            openTerminal: { [sessions, environment] in sessions.open($0, in: $1, environment: environment) },
            showTerminal: { [sessions] in sessions.shown.append($0) }, now: { [sessions] in sessions.time }
        )
    }

    /// Ends a turn, as the shell command of the script in place of `claude`.
    private static func stop(waiting: Bool = false) -> String {
        #"hook Stop '{"last_assistant_message":"Findings","background_tasks":["# + (waiting ? #"{"id":"1"}"# : "") + "]}'"
    }

    /// Writes down how it was run next to its worktree, then runs `then`.
    private func installClaude(
        starting: String = "",
        then: String = "\(stop()); exec sleep 600",
        drafting: String = #"echo '{"structured_output":{"findings":[{"file":"b.txt","line":1,"severity":"important","problem":"Two","reply":"Say three."}]}}'"#
    ) throws {
        let claude = root.appendingPathComponent("bin/claude")
        try write("""
            #!/bin/sh
            case " $* " in *" --fork-session "*) cat > /dev/null; \(drafting); exit;; esac
            out="$(dirname "$PWD")"
            hook() { printf '%s' "$2" | sh -c "$(plutil -extract "hooks.$1.0.hooks.0.command" raw -o - "$out/settings.json")"; }
            \(starting)
            pwd > "$out/pwd"
            git rev-parse HEAD > "$out/head"
            printf '%s\\n' "$@" > "$out/arguments"
            for prompt; do :; done
            printf '%s' "$prompt" > "$out/prompt"
            hook UserPromptSubmit '{}'
            \(then)
            """, to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    }

    /// Until the script has written down everything, and Nexus has seen it run.
    private func waitForAgent(_ model: ReviewsModel) async throws {
        try await until { model.tick(); return self.file("started", model) != nil && model["pr"]?.process != nil }
    }

    /// Until the review is ready or failed.
    private func untilDone(_ model: ReviewsModel) async throws {
        try await until { model.tick(); return model["pr"]?.isRunning != true }
        await model.settle()
    }

    /// Fails after a time no machine should need, so a slow one only waits longer.
    private func until(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < end, sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func folder(_ model: ReviewsModel) throws -> URL {
        URL(fileURLWithPath: try #require(model["pr"]?.worktree)).deletingLastPathComponent()
    }

    private func file(_ name: String, _ model: ReviewsModel) -> URL? {
        guard let worktree = model["pr"]?.worktree else { return nil }
        let file = URL(fileURLWithPath: worktree).deletingLastPathComponent().appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    private func recorded(_ name: String, _ review: Review?) throws -> String {
        let worktree = try #require(review?.worktree)
        return try String(contentsOf: URL(fileURLWithPath: worktree).deletingLastPathComponent().appendingPathComponent(name), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cloneState() throws -> [String] {
        try [
            git("symbolic-ref", "HEAD", in: clone), git("rev-parse", "HEAD", in: clone),
            git("status", "--porcelain", in: clone), git("for-each-ref", in: clone),
            String(contentsOf: clone.appendingPathComponent("a.txt"), encoding: .utf8),
        ]
    }

    private func worktreeCount() throws -> Int {
        try git("worktree", "list", "--porcelain", in: clone).split(separator: "\n").count { $0.hasPrefix("worktree ") }
    }

    private func runFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: reviewsRoot.path).filter { UUID(uuidString: $0) != nil }
    }

    private func write(_ text: String, to file: URL) throws {
        try fixture.write(text, to: file)
    }

    @discardableResult
    private func git(_ arguments: String..., in folder: URL) throws -> String {
        try fixture.git(arguments, in: folder)
    }
}
