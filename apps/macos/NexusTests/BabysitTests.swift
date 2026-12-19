import Foundation
import Testing
@testable import Nexus

@MainActor enum BabysitFixtures {
    static func babysitter(_ status: Babysitter.Status, of pr: PullRequest) -> Babysitter {
        var babysitter = Babysitter(
            runID: UUID(), id: pr.id, target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: "abc"), status: status
        )
        babysitter.sessionID = "session"
        return babysitter
    }

    static let states: [BabysitState] = [
        .starting, .watching, .needsMe, .cannotCheck(.network("Offline")), .stopped(.sessionEnded),
    ]

    /// Without claude, and with nothing on disk.
    static func model(
        showing babysitters: [Babysitter] = [], sessionStatus: @escaping @MainActor (String) -> AgentStatus? = { _ in nil }
    ) -> BabysitterModel {
        BabysitterModel(
            root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake(), loader: FakeActivity(), sessionStatus: sessionStatus, installHook: { "true" },
            environment: ["PATH": "/nonexistent", "HOME": "/nonexistent"], fallbackDirectories: [], openTerminal: { _, _ in }, showTerminal: { _ in },
            showing: babysitters
        )
    }

    static func comment(_ id: String, at time: TimeInterval, _ body: String = "Why?") -> PullRequestActivity.Comment {
        PullRequestActivity.Comment(
            id: id, kind: .comment, author: "sam", body: body, url: URL(string: "https://github.com/acme/app/pull/7#issuecomment-\(id)")!,
            date: Date(timeIntervalSince1970: time)
        )
    }

    static func failure(_ name: String) -> PullRequestActivity.FailedCheck {
        PullRequestActivity.FailedCheck(name: name, url: URL(string: "https://github.com/acme/app/actions/runs/55/job/99"))
    }
}

@MainActor final class FakeActivity: PullRequestActivityLoading {
    var result: Result<PullRequestActivity, GitHubError> = .success(
        PullRequestActivity(isOpen: true, commit: "c1", branch: "fix", headRepository: "acme/app")
    )

    @MainActor func activity(of number: Int, in repository: String) async throws -> PullRequestActivity { try result.get() }

    func change(_ change: (inout PullRequestActivity) -> Void) throws {
        var activity = try result.get()
        change(&activity)
        result = .success(activity)
    }
}

@MainActor struct BabysitLogTests {
    private func activity(
        _ commit: String = "c1", failed: [String] = [], comments: [PullRequestActivity.Comment] = []
    ) -> PullRequestActivity {
        PullRequestActivity(
            isOpen: true, commit: commit, branch: "fix", headRepository: "acme/app", failedChecks: failed.map(BabysitFixtures.failure), comments: comments
        )
    }

    @Test func raisesEachFailureOncePerCommit() {
        var log = BabysitLog()
        #expect(log.event(for: activity(failed: ["test"]))?.failedChecks.map(\.name) == ["test"])
        #expect(log.event(for: activity(failed: ["test"])) == nil)
        // It ran again, and failed again.
        #expect(log.event(for: activity()) == nil)
        #expect(log.event(for: activity(failed: ["test"])) == nil)
        #expect(log.event(for: activity(failed: ["test", "lint"]))?.failedChecks.map(\.name) == ["lint"])
        #expect(log.event(for: activity("c2", failed: ["test"]))?.failedChecks.map(\.run) == ["55"])
    }

    @Test func raisesOnlyNewCommentsAndEachOnce() throws {
        var log = BabysitLog()
        let old = [BabysitFixtures.comment("2", at: 20), BabysitFixtures.comment("3", at: 30)]
        #expect(log.event(for: activity(comments: old)) == nil)
        let new = BabysitFixtures.comment("4", at: 40)
        #expect(log.event(for: activity(comments: old + [new]))?.comments.map(\.id) == ["4"])
        #expect(log.event(for: activity(comments: old + [new])) == nil)
        // Deleting a comment brings an older one into GitHub's last 50.
        #expect(log.event(for: activity(comments: [BabysitFixtures.comment("1", at: 10)] + old)) == nil)

        let saved = try JSONDecoder().decode(BabysitLog.self, from: JSONEncoder().encode(log))
        #expect(saved == log)
    }
}

struct PullRequestActivityTests {
    private static func json(state: String = "OPEN", checks: String, next: String? = nil) -> String {
        """
        {"data": {"viewer": {"login": "me"}, "repository": {"pullRequest": {
          "state": "\(state)", "headRefName": "fix", "headRepository": {"nameWithOwner": "me/app"},
          "commits": {"nodes": [{"commit": {"oid": "c1", "statusCheckRollup": {"contexts": {
            "pageInfo": {"hasNextPage": \(next != nil), "endCursor": \(next.map { "\"\($0)\"" } ?? "null")}, "nodes": [\(checks)]}}}}]},
          "comments": {"nodes": [
            {"fullDatabaseId": "9007199254740993", "author": {"login": "sam"}, "body": "Why?", "url": "https://github.com/a/b/pull/7#c1", "createdAt": "2026-01-03T00:00:00Z"},
            {"fullDatabaseId": "2", "author": {"login": "Me"}, "body": "Because", "url": "https://github.com/a/b/pull/7#c2", "createdAt": "2026-01-04T00:00:00Z"}]},
          "reviews": {"nodes": [
            {"fullDatabaseId": "10", "state": "APPROVED", "author": {"login": "ann"}, "body": "", "url": "https://github.com/a/b/pull/7#r1", "submittedAt": "2026-01-01T00:00:00Z", "comments": {"nodes": []}},
            {"fullDatabaseId": "12", "state": "PENDING", "author": {"login": "me"}, "body": "Draft", "url": "https://github.com/a/b/pull/7#r3", "submittedAt": null, "comments": {"nodes": []}},
            {"fullDatabaseId": "11", "state": "CHANGES_REQUESTED", "author": null, "body": "Not yet", "url": "https://github.com/a/b/pull/7#r2", "submittedAt": "2026-01-02T00:00:00Z",
             "comments": {"nodes": [{"fullDatabaseId": "20", "author": {"login": "ann"}, "body": "Rename", "url": "https://github.com/a/b/pull/7#d1", "path": "a.txt", "line": 3}]}}]}
        }}}}
        """
    }

    @Test func readsFailedChecksAndOtherPeoplesComments() async throws {
        let transport = FakeTransport(json: Self.json(checks: """
            {"name": "test", "conclusion": "FAILURE", "detailsUrl": "https://github.com/me/app/actions/runs/55/job/99", "completedAt": "2026-01-05T00:00:00Z"},
            {"name": "lint", "conclusion": "SUCCESS", "detailsUrl": null}, {"name": "slow", "conclusion": null, "detailsUrl": null},
            {"context": "ci/other", "state": "ERROR", "targetUrl": "https://ci.example.com/1", "createdAt": "2026-01-06T00:00:00Z"}
            """))
        let loader = GitHubPullRequestActivity(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))
        let activity = try await loader.activity(of: 7, in: "acme/app")
        #expect(activity.isOpen)
        #expect(activity.commit == "c1" && activity.branch == "fix" && activity.headRepository == "me/app")
        #expect(activity.failedChecks.map(\.name) == ["test", "ci/other"])
        #expect(activity.failedChecks.map(\.run) == ["55", nil])
        #expect(activity.failedChecks.map(\.date) == [date("2026-01-05T00:00:00Z"), date("2026-01-06T00:00:00Z")])
        #expect(activity.comments.map(\.key) == ["review-11", "review_comment-20", "comment-9007199254740993"])
        #expect(activity.comments.map(\.author) == ["ghost", "ann", "sam"])
        #expect(activity.comments.map(\.requestsChanges) == [true, false, false])
        // A review's comments count from when it was submitted.
        #expect(activity.comments[0].date == activity.comments[1].date)
        #expect(activity.comments[1].path == "a.txt" && activity.comments[1].line == 3)
    }

    @Test func readsEveryPageOfChecks() async throws {
        let transport = FakeTransport { request in
            let isSecond = String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("\"checksAfter\":\"next\"")
            let name = isSecond ? "b" : "a"
            return (Data(Self.json(state: "MERGED", checks: #"{"name": "\#(name)", "conclusion": "TIMED_OUT"}"#, next: isSecond ? nil : "next").utf8), 200)
        }
        let loader = GitHubPullRequestActivity(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))
        let activity = try await loader.activity(of: 7, in: "acme/app")
        #expect(activity.failedChecks.map(\.name) == ["a", "b"])
        #expect(!activity.isOpen)
        #expect(transport.recordedRequests.count == 2)
    }
}

@MainActor struct BabysitCommandTests {
    private let directory = BabysitDirectory(url: URL(fileURLWithPath: "/Users/example/Application Support/run"))

    private func command(resumes: Bool = false, branch: String = "fix") -> BabysitCommand {
        BabysitCommand(
            claude: URL(fileURLWithPath: "/bin/claude"),
            target: ReviewTarget(repository: "acme/app", number: 7, url: URL(string: "https://github.com/acme/app/pull/7")!, headSHA: "c1"),
            sessionID: "s", directory: directory, resumes: resumes, pushRemote: "origin", branch: branch
        )
    }

    @Test func publishingAlwaysAsks() throws {
        let settings = try #require(JSONSerialization.jsonObject(with: BabysitCommand.settings(directory: directory, hook: "hook")) as? [String: Any])
        let permissions = try #require(settings["permissions"] as? [String: Any])
        let ask = try #require(permissions["ask"] as? [String])
        let allow = try #require(permissions["allow"] as? [String])
        let deny = try #require(permissions["deny"] as? [String])
        #expect(ask.contains("Bash(git push *)") && ask.contains("Bash(gh api *)") && ask.contains("Bash(gh pr comment *)"))
        #expect(deny.contains("Bash(gh pr merge *)") && deny.contains("Bash(git push --force*)"))
        #expect(!allow.contains { $0.contains("push") || $0.contains("comment") || $0.contains("api") || $0 == "Bash" || $0 == "Bash(*)" })
        #expect(permissions["disableBypassPermissionsMode"] as? String == "disable")
        #expect(permissions["disableAutoMode"] as? String == "disable")
        #expect(command().arguments.contains("--restricted"))
    }

    @Test func tellsNexusWhatTheSessionIsDoing() throws {
        let settings = try #require(JSONSerialization.jsonObject(with: BabysitCommand.settings(directory: directory, hook: "hook")) as? [String: Any])
        let hooks = try #require(settings["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == Set(ClaudeCodeAdapter.hookEvents))
        let commands = hooks["Stop"]?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
        #expect(commands == ["hook", "'/Users/example/Application Support/run/stop-hook'"])
    }

    @Test func pushesToThePullRequestsBranch() {
        #expect(command().context.contains("`git push origin HEAD:refs/heads/fix`"))
        // Git allows these in a branch's name.
        #expect(command(branch: "a;$(id)").context.contains("`git push origin 'HEAD:refs/heads/a;$(id)'`"))
        #expect(command().arguments.prefix(2) == ["--session-id", "s"])
        #expect(command(resumes: true).arguments.prefix(2) == ["--resume", "s"])
    }
}

@MainActor struct BabysitActionTests {
    @Test func offersTheMostUsefulActionFirst() {
        #expect(BabysitAction.available(for: nil) == [.start])
        #expect(BabysitAction.available(for: .watching) == [.stop, .show])
        #expect(BabysitAction.available(for: .needsMe) == [.show, .stop])
        #expect(BabysitAction.available(for: .stopped(.sessionEnded)) == [.startAgain, .remove])
        #expect(BabysitAction.available(for: .stopped(.folderMissing(path: "/a"))).first == .chooseFolder)
        // Whatever the state, it can be stopped.
        for state in BabysitFixtures.states { #expect(BabysitAction.action(for: "B", state: state) != nil) }
    }

    @Test func keysDoWhatsOnOffer() {
        #expect(BabysitAction.action(for: "b", state: nil) == .start)
        #expect(BabysitAction.action(for: "b", state: .starting) == nil)
        #expect(BabysitAction.action(for: "b", state: .needsMe) == .show)
        #expect(BabysitAction.action(for: "b", state: .stopped(.sessionEnded)) == .startAgain)
        #expect(BabysitAction.action(for: "B", state: nil) == nil)
        #expect(BabysitAction.action(for: "x", state: .watching) == nil)
    }

    @Test func onlyAsksBeforeAProposalGoes() {
        #expect(BabysitAction.stop.asks(for: .needsMe))
        #expect(!BabysitAction.stop.asks(for: .watching))
        #expect(!BabysitAction.remove.asks(for: .stopped(.sessionEnded)))
    }

    @Test func paletteHasTheActionsAndReachesPullRequestsOutsideTheList() {
        let pr = ReviewFixtures.pullRequest
        let entries = BabysitPalette.actions(selected: pr, state: .watching, terminal: .ghostty) { _ in }
        #expect(entries.map(\.title) == ["Stop Babysitting", "Show Babysitter in Ghostty"])
        #expect(entries.map(\.shortcut) == ["B", "b"])
        #expect(BabysitPalette.actions(selected: nil, state: nil, terminal: .terminal) { _ in }.isEmpty)
        #expect(BabysitPalette.others([BabysitFixtures.babysitter(.watching, of: pr)]) { _ in }.map(\.title) == ["Stop Babysitting"])
    }
}
