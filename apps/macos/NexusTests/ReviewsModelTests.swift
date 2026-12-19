import Foundation
import Testing
@testable import Nexus

/// Runs real Git against repositories in a temp folder, and a script in place
/// of `claude` that writes down how it was run.
@MainActor
@Suite(.serialized)
struct ReviewsModelTests {
    private let root: URL
    private let clone: URL
    private let remote: URL
    private let environment: [String: String]
    private let store = MemoryStore()
    private let recorder = AlertRecorder()
    private let pr = PullRequest(
        id: "pr", number: 7, title: "Add b", url: URL(string: "https://github.com/acme/app/pull/7")!, repository: "acme/app",
        author: "someone", isDraft: false, updatedAt: Date(timeIntervalSince1970: 1)
    )

    private var reviewsRoot: URL { root.appendingPathComponent("reviews") }
    private var hookRan: URL { root.appendingPathComponent("hook-ran") }

    init() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-reviews-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("bin"), withIntermediateDirectories: true)
        let physical = try #require(realpath(temp.path, nil))
        root = URL(fileURLWithPath: String(cString: physical))
        free(physical)
        remote = root.appendingPathComponent("github.com/acme/app.git")
        clone = root.appendingPathComponent("clone")
        environment = [
            "HOME": root.path, "PATH": "\(root.path)/bin:/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
        ]

        try git("init", "-q", "--bare", "-b", "main", remote.path, in: root)
        try git("clone", "-q", remote.path, clone.path, in: root)
        try write("one", to: clone.appendingPathComponent("a.txt"))
        try write("The clone's skill", to: clone.appendingPathComponent(".claude/skills/review/SKILL.md"))
        try git("add", ".", in: clone)
        try git("commit", "-qm", "One", in: clone)
        try git("push", "-q", "origin", "HEAD:main", in: clone)

        // The pull request, which also changes the skill and adds a Git hook.
        let fork = root.appendingPathComponent("fork")
        try git("clone", "-q", remote.path, fork.path, in: root)
        try write("two", to: fork.appendingPathComponent("b.txt"))
        try write("The pull request's skill", to: fork.appendingPathComponent(".claude/skills/review/SKILL.md"))
        let hook = fork.appendingPathComponent(".githooks/post-checkout")
        try write("#!/bin/sh\ntouch '\(hookRan.path)'\n", to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try git("add", ".", in: fork)
        try git("commit", "-qm", "Two", in: fork)
        try git("push", "-q", "origin", "HEAD:refs/pull/7/head", in: fork)

        // What the user has going on in their clone.
        try git("config", "core.hooksPath", ".githooks", in: clone)
        try git("checkout", "-q", "-b", "mine", in: clone)
        try write("changed", to: clone.appendingPathComponent("a.txt"))
        try write("new", to: clone.appendingPathComponent("untracked.txt"))
    }

    // MARK: Reviewing

    @Test func reviewsTheLatestCommitInItsOwnWorktree() async throws {
        try installClaude()
        let latest = try git("rev-parse", "refs/pull/7/head", in: remote)
        let before = try cloneState()
        let model = model()
        model.start(pr)
        #expect(model["pr"]?.status == .preparing)
        await model.settle()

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
        await model.settle()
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
        await first.settle()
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
        await model.settle()
        #expect(model["pr"]?.status == .ready)
        #expect(model["pr"]?.findings?.map(\.reply) == ["Findings"])
        #expect(recorder.alerts.count == 1)
    }

    @Test func aPostCutOffByQuittingCanBePostedAgainWithAWarning() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        await first.settle()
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

    @Test func aPullRequestsHooksAndSkillsDontRun() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        await model.settle()
        let review = try #require(model["pr"])
        #expect(!FileManager.default.fileExists(atPath: hookRan.path))
        let arguments = try recorded("arguments", review).split(separator: "\n").map(String.init)
        #expect(arguments.contains("--restricted"))
        let plugin = try #require(arguments.firstIndex(of: "--plugin-dir").map { arguments[$0 + 1] })
        let skill = try String(contentsOfFile: "\(plugin)/skills/review/SKILL.md", encoding: .utf8)
        #expect(skill == "The clone's skill")
    }

    @Test func gitInTheReviewCantPush() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        await model.settle()
        let review = try #require(model["pr"])
        #expect(try recorded("push", review) != "0")
        #expect(try git("for-each-ref", "refs/heads/from-review", in: remote).isEmpty)
    }

    @Test func aReviewRunsOnceAtATime() async throws {
        try installClaude()
        let model = model()
        model.start(pr)
        let run = model["pr"]?.runID
        model.start(pr)
        #expect(model["pr"]?.runID == run)
        await model.settle()
        model.start(pr)
        #expect(model["pr"]?.runID != run)
        await model.settle()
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
        let pid = try #require(Int32(recorded("pid", review)))

        model.remove("pr")
        #expect(model["pr"] == nil)
        await model.settle()
        #expect(kill(pid, 0) != 0)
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

    @Test func aFailedAgentSaysWhy() async throws {
        try installClaude(then: "echo 'Credit balance is too low' >&2; exit 3")
        let model = model()
        model.start(pr)
        await model.settle()
        #expect(model["pr"]?.problem == .agentFailed(status: 3, detail: "Credit balance is too low"))
        #expect(model["pr"]?.fix == .openSession)
        #expect(model.notice?.problem == model["pr"]?.problem)
        #expect(recorder.alerts.isEmpty)
        model.dismissNotice()
        #expect(model.notice == nil)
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
        await first.settle()
        #expect(first["pr"]?.status == .ready)

        let second = model(folder: nil, choose: { asked.append($0); return nil })
        second.start(pr)
        await second.settle()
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

    @Test func openingTheSessionKeepsTheRestrictions() async throws {
        try installClaude()
        var opened: [URL] = []
        let model = model(openTerminal: { opened.append($0) })
        model.start(pr)
        await model.settle()
        model.openSession("pr")
        let script = try String(contentsOf: #require(opened.first), encoding: .utf8)
        let review = try #require(model["pr"])
        #expect(script.contains("'--resume' '\(try #require(review.sessionID))'"))
        #expect(script.contains("'--restricted'"))
        #expect(script.contains("'Bash(git push *)'"))
        #expect(script.contains(ReviewCommand.blockedPushScheme))
        #expect(script.contains("cd '\(try #require(review.worktree))'"))
    }

    @Test func reviewsAreKeptBetweenLaunches() async throws {
        try installClaude()
        let first = model()
        first.start(pr)
        await first.settle()
        #expect(model()["pr"] == first["pr"])
    }

    @Test func quittingStopsTheAgentAndKeepsTheWorktree() async throws {
        try installClaude(then: "exec sleep 600")
        let first = model()
        first.start(pr)
        try await waitForAgent(first)
        let pid = try #require(Int32(recorded("pid", first["pr"])))
        first.stopForQuit()
        await first.settle()
        #expect(kill(pid, 0) != 0)

        let next = model()
        #expect(next["pr"]?.problem == .interrupted)
        #expect(next["pr"]?.canOpenSession == true)
        next.remove("pr")
        await next.settle()
        #expect(try worktreeCount() == 1)
        #expect(try runFolders().isEmpty)
    }

    // MARK: - Helpers

    private func model(
        openTerminal: @escaping @MainActor (URL) -> Void = { _ in }
    ) -> ReviewsModel {
        model(folder: clone, openTerminal: openTerminal)
    }

    private func model(
        folder: URL?,
        openTerminal: @escaping @MainActor (URL) -> Void = { _ in },
        choose: @escaping @MainActor (String) -> URL? = { _ in nil }
    ) -> ReviewsModel {
        if let folder {
            store.set(try? JSONEncoder().encode(["acme/app": folder.path]), forKey: CloneFolders.key)
        }
        return ReviewsModel(
            root: reviewsRoot, clones: CloneFolders(store: store, chooseFolder: { repository, _ in choose(repository) }), alerts: recorder,
            environment: environment, fallbackDirectories: [], openTerminal: openTerminal
        )
    }

    /// Writes down how it was run next to its worktree, then runs `then`.
    private func installClaude(
        then: String = "echo Findings",
        drafting: String = #"echo '{"structured_output":{"findings":[{"file":"b.txt","line":1,"severity":"important","problem":"Two","reply":"Say three."}]}}'"#
    ) throws {
        let claude = root.appendingPathComponent("bin/claude")
        try write("""
            #!/bin/sh
            case " $* " in *" --fork-session "*) cat > /dev/null; \(drafting); exit;; esac
            out="$(dirname "$PWD")"
            pwd > "$out/pwd"
            git rev-parse HEAD > "$out/head"
            printf '%s\\n' "$@" > "$out/arguments"
            cat > "$out/prompt"
            git push -q origin HEAD:refs/heads/from-review 2> "$out/push-error"
            echo $? > "$out/push"
            echo $$ > "$out/pid.new" && mv "$out/pid.new" "$out/pid"
            \(then)
            """, to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    }

    /// Until the script has written down everything.
    private func waitForAgent(_ model: ReviewsModel) async throws {
        func isRunning() -> Bool {
            guard let worktree = model["pr"]?.worktree else { return false }
            let pid = URL(fileURLWithPath: worktree).deletingLastPathComponent().appendingPathComponent("pid")
            return FileManager.default.fileExists(atPath: pid.path)
        }
        for _ in 0 ..< 3000 where !isRunning() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(isRunning())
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
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func git(_ arguments: String..., in folder: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
