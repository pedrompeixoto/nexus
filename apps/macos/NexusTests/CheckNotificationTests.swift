import Foundation
import Testing
@testable import Nexus

private let launch = date("2026-12-12T10:00:00Z")
private let before = date("2026-12-12T09:50:00Z")
private let after = date("2026-12-12T10:05:00Z")

private func pullRequest(_ number: Int = 12, title: String = "Fix login redirect") -> PullRequest {
    PullRequest(
        id: "PR\(number)", number: number, title: title, url: URL(string: "https://github.com/acme/widgets/pull/\(number)")!,
        repository: "acme/widgets", author: "pat-example", isDraft: false, updatedAt: launch
    )
}

/// What GitHub says about CI, without the network.
@MainActor final class FakeChecks: PullRequestChecksLoading {
    var checks: [PullRequestChecks] = []
    var error: GitHubError?
    var problem: GitHubError?

    init(error: GitHubError? = nil) { self.error = error }

    @MainActor func checks() async throws -> PullRequestChecksResult {
        if let error { throw error }
        return PullRequestChecksResult(checks: checks, problem: problem)
    }

    func set(_ state: PullRequestChecks.State, commit: String = "c1", on numbers: Int...) {
        checks = numbers.map { PullRequestChecks(pullRequest: pullRequest($0), commit: commit, state: state) }
    }
}

@MainActor private final class FakeFailures: PullRequestActivityLoading {
    var commit = "c1"
    var isOpen = true
    var failed: [(name: String, date: Date?)] = [("Test", after)]
    var errors: [Int: any Error] = [:]
    private(set) var requests: [Int] = []

    @MainActor func activity(of number: Int, in repository: String) async throws -> PullRequestActivity {
        requests.append(number)
        if let error = errors[number] { throw error }
        return PullRequestActivity(
            isOpen: isOpen, commit: commit, branch: "fix", headRepository: repository,
            failedChecks: failed.map { PullRequestActivity.FailedCheck(name: $0.name, url: nil, date: $0.date) }
        )
    }
}

struct CheckAlertsTests {
    @Test func anAlertShowsThePRTheRepoAndWhatFailed() {
        let alert = CheckAlerts.alert(for: FailedChecks(pullRequest: pullRequest(), commit: "c1", names: ["Test", "Package", "Test"]))
        #expect(alert.title == "CI failed on Fix login redirect")
        #expect(alert.subtitle == "acme/widgets #12")
        #expect(alert.body == "Test and Package failed.")
        #expect(alert.spokenText == "CI failed on Fix login redirect in widgets")
        #expect(alert.url == URL(string: "https://github.com/acme/widgets/pull/12/checks"))
        #expect(alert.group == "acme/widgets#12")
    }

    @Test func moreThanThreeBecomeOneSummary() {
        func failures(_ count: Int) -> [FailedChecks] {
            (1 ... count).map { FailedChecks(pullRequest: pullRequest($0), commit: "c1", names: ["Test"]) }
        }
        #expect(CheckAlerts.alerts(for: failures(3)).count == 3)
        let alerts = CheckAlerts.alerts(for: failures(4))
        #expect(alerts.map(\.title) == ["CI failed on 4 PRs"])
        #expect(alerts.first?.body == "widgets #1, widgets #2 and 2 others.")
        #expect(alerts.first?.url == CheckAlerts.summaryURL)
    }
}

@MainActor struct CheckWatcherTests {
    private let checks = FakeChecks()
    private let failures = FakeFailures()
    private let recorder = AlertRecorder()

    private func makeWatcher(sleep: @escaping (Duration) async throws -> Void = { _ in }) -> CheckWatcher {
        CheckWatcher(notifier: recorder, loader: checks, activity: failures, now: { launch }, sleep: sleep)
    }

    private func check(_ watcher: CheckWatcher) async {
        await watcher.check()
        await watcher.delivery?.value
    }

    @Test func alertsOnceForEachCommitThatFails() async {
        let watcher = makeWatcher()
        checks.set(.other, on: 12)
        await check(watcher)
        #expect(recorder.alerts.isEmpty)
        #expect(failures.requests.isEmpty)

        checks.set(.failing(1), on: 12)
        await check(watcher)
        // Still failing, then running again, then failing again.
        await check(watcher)
        checks.set(.other, on: 12)
        await check(watcher)
        checks.set(.failing(1), on: 12)
        await check(watcher)
        #expect(recorder.alerts.map(\.id) == ["ci-PR12-c1"])
        #expect(failures.requests == [12])

        checks.set(.failing(1), commit: "c2", on: 12)
        failures.commit = "c2"
        await check(watcher)
        #expect(recorder.alerts.map(\.id) == ["ci-PR12-c1", "ci-PR12-c2"])
    }

    @Test func alertsAgainWhenItPassedInBetween() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        await check(watcher)
        checks.set(.passing, on: 12)
        await check(watcher)
        checks.set(.failing(1), on: 12)
        await check(watcher)
        #expect(recorder.alerts.count == 2)
    }

    @Test func failuresFromBeforeLaunchNeverAlert() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        failures.failed = [("Test", before), ("Lint", nil)]
        await check(watcher)
        await check(watcher)
        #expect(recorder.alerts.isEmpty)
        // It isn't looked up every minute.
        #expect(failures.requests == [12])
    }

    @Test func aCheckThatFailsAfterLaunchAlertsNextToAnOldFailure() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        failures.failed = [("Lint", before)]
        await check(watcher)
        checks.set(.failing(2), on: 12)
        failures.failed = [("Lint", before), ("Test", after)]
        await check(watcher)
        #expect(recorder.alerts.map(\.body) == ["Lint and Test failed."])
    }

    @Test func anOldFailureThatFailsAgainAfterARerunAlerts() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        failures.failed = [("Lint", before)]
        await check(watcher)
        checks.set(.other, on: 12)
        await check(watcher)
        checks.set(.failing(1), on: 12)
        failures.failed = [("Lint", after)]
        await check(watcher)
        #expect(recorder.alerts.count == 1)
    }

    @Test func saysWhenGitHubLeavesSomeOutAndStillAlertsAboutTheOthers() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        checks.problem = .api("SAML")
        await check(watcher)
        #expect(recorder.alerts.count == 1)
        #expect(watcher.lastError == .api("SAML"))
        #expect(watcher.isPartial)

        checks.error = .notLoggedIn
        await check(watcher)
        #expect(!watcher.isPartial)
    }

    @Test func looksAgainWhenTheFailureIsGoneOrThereWasAPush() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        failures.failed = []
        await check(watcher)
        failures.failed = [("Test", after)]
        failures.commit = "c2"
        await check(watcher)
        failures.commit = "c1"
        failures.isOpen = false
        await check(watcher)
        #expect(recorder.alerts.isEmpty)

        failures.isOpen = true
        await check(watcher)
        #expect(recorder.alerts.count == 1)
    }

    @Test func aPullRequestThatCannotLoadIsTriedAgainWithoutRepeatingTheOthers() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12, 13)
        failures.errors = [12: GitHubError.network("Offline")]
        await check(watcher)
        #expect(recorder.alerts.map(\.id) == ["ci-PR13-c1"])
        #expect(watcher.lastError == .network("Offline"))

        failures.errors = [:]
        await check(watcher)
        #expect(recorder.alerts.map(\.id) == ["ci-PR13-c1", "ci-PR12-c1"])
        #expect(watcher.lastError == nil)
    }

    @Test func aCancelledCheckAlertsAboutNothingAndForgetsNothing() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12, 13)
        failures.errors = [13: CancellationError()]
        await check(watcher)
        #expect(recorder.alerts.isEmpty)
        #expect(watcher.lastError == nil)
        #expect(watcher.lastCheck == nil)

        failures.errors = [:]
        await check(watcher)
        #expect(recorder.alerts.count == 2)
    }

    @Test func aFailedSearchStaysQuietAndTheNextCheckRecovers() async {
        let watcher = makeWatcher()
        checks.set(.failing(1), on: 12)
        checks.error = .notLoggedIn
        await check(watcher)
        #expect(watcher.lastError == .notLoggedIn)
        #expect(recorder.alerts.isEmpty)
        checks.error = nil
        await check(watcher)
        #expect(recorder.alerts.count == 1)
    }

    @Test func runChecksAboutOnceAMinuteUntilCancelled() async {
        var delays: [Duration] = []
        let watcher = makeWatcher {
            delays.append($0)
            if delays.count == 3 { throw CancellationError() }
        }
        await watcher.run()
        #expect(delays == [.seconds(60), .seconds(60), .seconds(60)])
    }
}

struct PullRequestChecksTests {
    private func node(_ id: String, rollup: String?, runs: [String: Int] = [:], statuses: [String: Int] = [:]) -> String {
        func counts(_ counts: [String: Int]) -> String {
            "[" + counts.map { "{\"state\":\"\($0.key)\",\"count\":\($0.value)}" }.joined(separator: ",") + "]"
        }
        let rollup = rollup.map {
            "{\"state\":\"\($0)\",\"contexts\":{\"checkRunCountsByState\":\(counts(runs)),\"statusContextCountsByState\":\(counts(statuses))}}"
        } ?? "null"
        return "{\"id\":\"\(id)\",\"commits\":{\"nodes\":[{\"commit\":{\"oid\":\"commit-\(id)\",\"statusCheckRollup\":\(rollup)}}]}}"
    }

    private static func isSearch(_ request: URLRequest) -> Bool {
        String(decoding: request.httpBody!, as: UTF8.self).contains("ISSUE_ADVANCED")
    }

    private static func ids(of request: URLRequest) -> [String] {
        struct Body: Decodable {
            struct Variables: Decodable { let ids: [String] }
            let variables: Variables
        }
        return try! JSONDecoder().decode(Body.self, from: request.httpBody!).variables.ids
    }

    @Test func findsOpenPullRequestsTheUserOpenedOrIsAssignedTo() async throws {
        let nodes = [
            node("a", rollup: "FAILURE", runs: ["FAILURE": 1, "IN_PROGRESS": 2]),
            node("b", rollup: "FAILURE", runs: ["CANCELLED": 1, "FAILURE": 0]),
            node("c", rollup: "SUCCESS", runs: ["SUCCESS": 3]),
            node("d", rollup: "ERROR", statuses: ["ERROR": 1]),
            node("e", rollup: nil),
            "null",
            #"{"id":"g","commits":{"nodes":[null]}}"#,
            node("h", rollup: "FAILURE", runs: ["CANCELLED": 1, "SUCCESS": 2]),
            node("i", rollup: "PENDING", runs: ["QUEUED": 1, "SUCCESS": 2]),
        ]
        let transport = FakeTransport.responses { request in
            Self.isSearch(request)
                ? .init(body: searchPage(nodes: ["a", "b", "c", "d", "e", "f", "g", "h", "i"].map { prNode(id: $0) }))
                : .init(body: "{\"data\":{\"nodes\":[\(nodes.joined(separator: ","))]}}")
        }
        let checks = try await GitHubPullRequestChecks(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport)).checks().checks

        #expect(searchVariables(of: transport.recordedRequests[0]).query == "is:pr is:open (author:@me OR assignee:@me) sort:updated-desc")
        #expect(checks.map(\.pullRequest.id) == ["a", "b", "c", "d", "e", "h", "i"])
        #expect(checks.map(\.state) == [.failing(1), .other, .passing, .failing(1), .other, .passing, .other])
        #expect(checks.first?.commit == "commit-a")
    }

    @Test func asksForFewerAtOnceWhenGitHubTimesOut() async throws {
        let ids = (0 ..< 30).map { "p\($0)" }
        let transport = FakeTransport.responses { request in
            if Self.isSearch(request) { return .init(body: searchPage(nodes: ids.map { prNode(id: $0) })) }
            let asked = Self.ids(of: request)
            guard asked.count <= 12 else { return .init(body: "{}", status: 502) }
            return .init(body: "{\"data\":{\"nodes\":[\(asked.map { node($0, rollup: "SUCCESS") }.joined(separator: ","))]}}")
        }
        let checks = try await GitHubPullRequestChecks(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport)).checks()
        #expect(checks.checks.map(\.pullRequest.id) == ids)
        #expect(checks.problem == nil)
    }

    @Test func pagesThroughTheSearchWhenGitHubTimesOut() async throws {
        let transport = FakeTransport.responses { request in
            guard Self.isSearch(request) else {
                return .init(body: "{\"data\":{\"nodes\":[\(Self.ids(of: request).map { node($0, rollup: "SUCCESS") }.joined(separator: ","))]}}")
            }
            if pageSize(of: request) > 50 { return .init(body: "{}", status: 502) }
            return searchVariables(of: request).after == nil
                ? .init(body: searchPage(nodes: [prNode(id: "a")], hasNextPage: true, endCursor: "next"))
                : .init(body: searchPage(nodes: [prNode(id: "b")]))
        }
        let result = try await GitHubPullRequestChecks(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport)).checks()
        #expect(result.checks.map(\.pullRequest.id) == ["a", "b"])
    }

    @Test func pullRequestsThatGitHubCannotAnswerForDoNotHoldUpTheOthers() async throws {
        let ids = (0 ..< 30).map { "p\($0)" }
        let transport = FakeTransport.responses { request in
            if Self.isSearch(request) { return .init(body: searchPage(nodes: ids.map { prNode(id: $0) })) }
            let asked = Self.ids(of: request)
            guard !asked.contains("p0") else { return .init(body: "{}", status: 502) }
            return .init(body: "{\"data\":{\"nodes\":[\(asked.map { node($0, rollup: "SUCCESS") }.joined(separator: ","))]}}")
        }
        let result = try await GitHubPullRequestChecks(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport)).checks()
        #expect(result.checks.count >= 25)
        #expect(result.checks.last?.pullRequest.id == "p29")
        #expect(result.problem == .unavailable(status: 502))
    }
}
