import Foundation
import Synchronization
import Testing
@testable import Nexus

private let me = "pat-example"

private func pullRequest(
    _ title: String = "Fix login redirect", repo: String = "acme/widgets", number: Int = 12, reason: ThreadReason = .author
) -> CommentedPullRequest {
    CommentedPullRequest(title: title, repository: repo, repositoryName: String(repo.split(separator: "/").last!), number: number, reason: reason)
}

private func comment(
    _ id: String, by author: String = "ana-example", kind: PullRequestComment.Kind = .comment, body: String = "Looks good.",
    at created: String = "2026-12-12T10:05:00Z", on pr: CommentedPullRequest = pullRequest()
) -> PullRequestComment {
    PullRequestComment(id: id, kind: kind, author: author, body: body, url: URL(string: "https://github.com/\(pr.repository)/pull/\(pr.number)#\(id)")!,
                       createdAt: date(created), pullRequest: pr)
}

struct CommentAlertsTests {
    @Test func upToThreeCommentsAlertOneByOneOldestFirst() {
        let alerts = CommentAlerts.alerts(for: [
            comment("c2", at: "2026-12-12T10:06:00Z"),
            comment("c1", at: "2026-12-12T10:05:00Z"),
            comment("c3", at: "2026-12-12T10:07:00Z"),
        ], me: me)
        #expect(alerts.map(\.id) == ["c1", "c2", "c3"])
    }

    @Test func anAlertShowsWhoThePRTheRepoAndTheStartOfTheComment() throws {
        let alert = try #require(CommentAlerts.alerts(for: [comment("c1", body: "Can we add a test\nfor the redirect?")], me: me).first)
        #expect(alert.title == "ana-example commented on Fix login redirect")
        #expect(alert.subtitle == "acme/widgets #12")
        #expect(alert.body == "Can we add a test for the redirect?")
        #expect(alert.spokenText == "ana-example commented on Fix login redirect in widgets")
        #expect(alert.url == URL(string: "https://github.com/acme/widgets/pull/12#c1"))
        #expect(alert.group == "acme/widgets#12")
    }

    @Test func moreThanThreeBecomeOneSummary() throws {
        let gadgets = pullRequest("Add dark mode toggle", repo: "acme/gadgets", number: 3)
        let docs = pullRequest("Update the setup guide", repo: "acme/docs", number: 40, reason: .comment)
        let alerts = CommentAlerts.alerts(for: [
            comment("c1"), comment("c2", by: "sam-example"),
            comment("c3", on: gadgets), comment("c4", by: "lee-example", on: gadgets),
            comment("c5", by: "kim-example", on: docs),
        ], me: me)

        let summary = try #require(alerts.first)
        #expect(alerts.count == 1)
        #expect(summary.title == "5 new comments on 3 PRs")
        #expect(summary.spokenText == "5 new comments on 3 PRs")
        #expect(summary.body == "From ana-example, sam-example and 2 others.")
        #expect(summary.url == URL(string: "https://github.com/notifications"))
    }

    @Test func summaryOfOnePR() {
        let alerts = CommentAlerts.alerts(for: (1 ... 4).map { comment("c\($0)", by: $0.isMultiple(of: 2) ? "sam-example" : "ana-example") }, me: me)
        #expect(alerts.map(\.title) == ["4 new comments on 1 PR"])
        #expect(alerts.first?.body == "From ana-example and sam-example.")
    }

    @Test(arguments: [
        (PullRequestComment.Kind.comment, ThreadReason.author, "Looks good.", "commented on"),
        (.comment, .comment, "Looks good.", "replied on"),
        (.reviewComment(isReply: true), .author, "Fixed in the next commit.", "replied on"),
        (.reviewComment(isReply: false), .author, "Typo here.", "commented on"),
        (.reviewComment(isReply: false), .comment, "Typo here.", "replied on"),
        (.review(.approved), .author, "", "approved"),
        (.review(.changesRequested), .author, "Needs a test.", "requested changes on"),
        (.review(.commented), .author, "A few notes.", "reviewed"),
        (.comment, .mention, "@pat-example can you take a look?", "mentioned you on"),
        (.reviewComment(isReply: true), .comment, "cc @PAT-EXAMPLE", "mentioned you on"),
        (.comment, .mention, "@pat-examples is someone else", "commented on"),
    ] as [(PullRequestComment.Kind, ThreadReason, String, String)])
    func describesWhatHappened(kind: PullRequestComment.Kind, reason: ThreadReason, body: String, verb: String) {
        let c = comment("c", kind: kind, body: body, on: pullRequest(reason: reason))
        #expect(CommentAlerts.verb(for: c, me: me) == verb)
    }

    @Test(arguments: [
        ("@pat-example hi", true),
        ("hi @pat-example.", true),
        ("(@pat-example)", true),
        ("@pat-example-two hi", false),
        ("mail pat@pat-example.com", false),
        ("@pat-exampl", false),
        ("no mention", false),
    ])
    func findsMentions(body: String, expected: Bool) {
        #expect(CommentAlerts.mentions(body, login: me) == expected)
    }

    @Test func excerptDropsQuotesAndKeepsOneLine() {
        #expect(CommentAlerts.excerpt(of: "> Should this retry?\n\nYes,   it retries\nthree times.") == "Yes, it retries three times.")
        #expect(CommentAlerts.excerpt(of: "> only a quote") == "> only a quote")
        let long = String(repeating: "word ", count: 60)
        let excerpt = CommentAlerts.excerpt(of: long)
        #expect(excerpt.count <= CommentAlerts.excerptLength)
        #expect(excerpt.hasSuffix("…"))
    }

    @Test func approvalWithoutWordsSaysSo() {
        let alert = CommentAlerts.alert(for: comment("r1", kind: .review(.approved), body: ""), me: me)
        #expect(alert.body == "Approved these changes.")
    }
}

struct ThreadMappingTests {
    private func thread(type: String = "PullRequest", reason: String = "author", url: String? = "https://api.github.com/repos/acme/widgets/pulls/12") throws -> NotificationThread {
        try GitHubClient.decodeREST(Data(threadJSON(id: "1", reason: reason, updatedAt: "2026-12-12T10:05:00Z", type: type, subjectURL: url).utf8))
    }

    @Test(arguments: ["author", "comment", "mention"])
    func notifiesAboutPullRequestThreads(reason: String) throws {
        let pr = try #require(try thread(reason: reason).pullRequest)
        #expect(pr.repository == "acme/widgets")
        #expect(pr.repositoryName == "widgets")
        #expect(pr.number == 12)
        #expect(pr.title == "Fix login redirect")
        #expect(pr.reason.rawValue == reason)
    }

    @Test(arguments: ["review_requested", "ci_activity", "state_change", "team_mention", "subscribed", "assign", "manual"])
    func otherReasonsNeverNotify(reason: String) throws {
        #expect(try thread(reason: reason).pullRequest == nil)
    }

    @Test func issuesAndReleasesNeverNotify() throws {
        #expect(try thread(type: "Issue", url: "https://api.github.com/repos/acme/widgets/issues/12").pullRequest == nil)
        #expect(try thread(type: "Release", url: nil).pullRequest == nil)
    }

    @Test func reviewsBecomeCommentsOnlyWhenTheySaySomething() {
        func review(_ state: String, body: String?, reason: ThreadReason = .author) -> PullRequestComment? {
            PullRequestComment(
                ReviewPayload(id: 1, user: GitHubUser(login: "ana-example"), body: body, state: state,
                              htmlURL: URL(string: "https://github.com/acme/widgets/pull/12#pullrequestreview-1")!,
                              submittedAt: date("2026-12-12T10:05:00Z")),
                on: pullRequest(reason: reason)
            )
        }
        #expect(review("APPROVED", body: "")?.kind == .review(.approved))
        #expect(review("CHANGES_REQUESTED", body: "Needs a test.")?.kind == .review(.changesRequested))
        #expect(review("COMMENTED", body: "Some notes.")?.kind == .review(.commented))
        #expect(review("COMMENTED", body: "") == nil)
        #expect(review("PENDING", body: "draft") == nil)
        #expect(review("DISMISSED", body: "old") == nil)
        #expect(review("APPROVED", body: "", reason: .comment) == nil)
        #expect(review("APPROVED", body: "Nice work.", reason: .comment)?.kind == .review(.approved))
    }
}

private final class FakeGitHub: @unchecked Sendable {
    struct State {
        var threads: [String] = []
        var lastModified: String? = "Sat, 12 Dec 2026 10:00:00 GMT"
        var etag = "\"v1\""
        var pollInterval: String? = "60"
        var issueComments: [String: [String]] = [:]
        var reviewComments: [String: [String]] = [:]
        var reviews: [String: [String]] = [:]
        var failingPaths: Set<String> = []
        var cancelledPaths: Set<String> = []
    }

    let state = Mutex(State())

    lazy var transport = FakeTransport.responses({ [unowned self] request in try self.respond(request) })

    func update(_ change: (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    private func respond(_ request: URLRequest) throws -> FakeTransport.Response {
        let path = request.url!.path
        return try state.withLock { s in
            if s.failingPaths.contains(path) { throw URLError(.timedOut) }
            if s.cancelledPaths.contains(path) { throw URLError(.cancelled) }
            switch path {
            case "/notifications":
                var headers = ["ETag": s.etag]
                headers["Last-Modified"] = s.lastModified
                headers["X-Poll-Interval"] = s.pollInterval
                if request.value(forHTTPHeaderField: "If-None-Match") == s.etag {
                    return .init(body: "", status: 304, headers: headers)
                }
                return .init(body: "[\(s.threads.joined(separator: ","))]", headers: headers)
            case "/user":
                return .init(body: #"{"login":"\#(me)"}"#)
            default:
                let parts = path.split(separator: "/").map(String.init)
                // /repos/{owner}/{repo}/{issues|pulls}/{number}/{comments|reviews}
                guard parts.count == 6 else { return .init(body: "{}", status: 404) }
                let key = "\(parts[1])/\(parts[2])#\(parts[4])"
                let list: [String] = switch (parts[3], parts[5]) {
                case ("issues", "comments"): s.issueComments[key] ?? []
                case ("pulls", "comments"): s.reviewComments[key] ?? []
                case ("pulls", "reviews"): s.reviews[key] ?? []
                default: []
                }
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func number(_ name: String) -> Int? { query.first { $0.name == name }?.value.flatMap(Int.init) }
                let size = number("per_page") ?? 30
                let page = list.dropFirst(((number("page") ?? 1) - 1) * size).prefix(size)
                return .init(body: "[\(page.joined(separator: ","))]")
            }
        }
    }

    var requestedPaths: [String] { transport.recordedRequests.map { $0.url!.path } }
}

private func threadJSON(
    id: String, reason: String = "author", updatedAt: String, type: String = "PullRequest",
    repo: String = "acme/widgets", number: Int = 12, title: String = "Fix login redirect",
    subjectURL: String? = nil
) -> String {
    let url = subjectURL ?? (type == "PullRequest" ? "https://api.github.com/repos/\(repo)/pulls/\(number)" : nil)
    let urlJSON = url.map { "\"\($0)\"" } ?? "null"
    let name = repo.split(separator: "/").last!
    return """
        {"id":"\(id)","reason":"\(reason)","updated_at":"\(updatedAt)","unread":true,
        "subject":{"title":"\(title)","url":\(urlJSON),"latest_comment_url":null,"type":"\(type)"},
        "repository":{"full_name":"\(repo)","name":"\(name)"}}
        """
}

private func issueCommentJSON(_ id: Int, by login: String, body: String = "Looks good.", at created: String, repo: String = "acme/widgets", number: Int = 12) -> String {
    """
    {"id":\(id),"user":{"login":"\(login)","type":"User"},"body":"\(body)",
    "html_url":"https://github.com/\(repo)/pull/\(number)#issuecomment-\(id)","created_at":"\(created)","updated_at":"\(created)"}
    """
}

private func reviewCommentJSON(_ id: Int, by login: String, body: String = "Fixed.", at created: String, inReplyTo: Int? = nil) -> String {
    """
    {"id":\(id),"user":{"login":"\(login)"},"body":"\(body)","in_reply_to_id":\(inReplyTo.map(String.init) ?? "null"),
    "html_url":"https://github.com/acme/widgets/pull/12#discussion_r\(id)","created_at":"\(created)","updated_at":"\(created)"}
    """
}

private func reviewJSON(_ id: Int, by login: String, state: String, body: String = "", at submitted: String) -> String {
    """
    {"id":\(id),"user":{"login":"\(login)"},"body":"\(body)","state":"\(state)",
    "html_url":"https://github.com/acme/widgets/pull/12#pullrequestreview-\(id)","submitted_at":"\(submitted)"}
    """
}

@MainActor
@discardableResult
private func checkAndDeliver(_ watcher: CommentWatcher) async -> Duration {
    let delay = await watcher.check()
    await watcher.delivery?.value
    return delay
}

@MainActor
struct CommentWatcherTests {
    private let launch = date("2026-12-12T10:00:00Z")

    private func watcher(
        _ github: FakeGitHub, notifier: any AlertDelivering, tokens: CountingTokenProvider = CountingTokenProvider()
    ) -> CommentWatcher {
        let clock = TestClock(launch)
        return CommentWatcher(notifier: notifier, tokenProvider: tokens, client: GitHubClient(transport: github.transport), now: { clock.now })
    }

    @Test func alertsAboutOthersCommentsAfterLaunchOnly() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:06:00Z")]
            $0.issueComments["acme/widgets#12"] = [
                issueCommentJSON(1, by: "ana-example", body: "From before launch", at: "2026-12-12T09:59:00Z"),
                issueCommentJSON(2, by: me, body: "My own", at: "2026-12-12T10:02:00Z"),
                issueCommentJSON(3, by: "PAT-EXAMPLE", body: "Also mine", at: "2026-12-12T10:03:00Z"),
                issueCommentJSON(4, by: "ana-example", body: "New one", at: "2026-12-12T10:05:00Z"),
            ]
        }
        let recorder = AlertRecorder()
        await checkAndDeliver(watcher(github, notifier: recorder))

        #expect(recorder.alerts.map(\.id) == ["issue-comment-4"])
        #expect(recorder.alerts.first?.body == "New one")
    }

    @Test func threadsLastUpdatedBeforeLaunchAreNotFetched() async {
        let github = FakeGitHub()
        github.update { $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T09:30:00Z")] }
        let recorder = AlertRecorder()
        await checkAndDeliver(watcher(github, notifier: recorder))

        #expect(recorder.batches.isEmpty)
        #expect(github.requestedPaths == ["/notifications"])
    }

    @Test func reviewCommentsRepliesAndReviewsAllCount() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", reason: "comment", updatedAt: "2026-12-12T10:09:00Z")]
            $0.reviewComments["acme/widgets#12"] = [
                reviewCommentJSON(10, by: me, body: "Why this?", at: "2026-12-12T10:01:00Z"),
                reviewCommentJSON(11, by: "ana-example", body: "Because of the cache.", at: "2026-12-12T10:02:00Z", inReplyTo: 10),
            ]
            $0.reviews["acme/widgets#12"] = [
                reviewJSON(20, by: "sam-example", state: "COMMENTED", body: "", at: "2026-12-12T10:02:00Z"),
                reviewJSON(21, by: "sam-example", state: "CHANGES_REQUESTED", body: "Please add a test.", at: "2026-12-12T10:08:00Z"),
            ]
        }
        let recorder = AlertRecorder()
        await checkAndDeliver(watcher(github, notifier: recorder))

        #expect(recorder.alerts.map(\.id) == ["review-comment-11", "review-21"])
        #expect(recorder.alerts.map(\.title) == [
            "ana-example replied on Fix login redirect",
            "sam-example requested changes on Fix login redirect",
        ])
        #expect(recorder.alerts.first?.url == URL(string: "https://github.com/acme/widgets/pull/12#discussion_r11"))
    }

    @Test(arguments: [(99, 1), (150, 2)]) func alertsAboutANewReviewAfterManyOldOnes(old: Int, requests: Int) async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:06:00Z")]
            $0.reviews["acme/widgets#12"] = (1 ..< old).map {
                reviewJSON($0, by: "sam-example", state: "COMMENTED", body: "Old", at: "2026-12-11T10:00:00Z")
            } + [reviewJSON(1000, by: "ana-example", state: "APPROVED", at: "2026-12-12T10:05:00Z")]
        }
        let recorder = AlertRecorder()
        await checkAndDeliver(watcher(github, notifier: recorder))

        #expect(recorder.alerts.map(\.id) == ["review-1000"])
        #expect(github.requestedPaths.count { $0.hasSuffix("/reviews") } == requests)
    }

    @Test(arguments: [String?.some("Sat, 12 Dec 2026 10:00:00 GMT"), nil])
    func pollsWithGitHubsValidatorsAndA304FetchesNothingElse(lastModified: String?) async {
        let github = FakeGitHub()
        github.update { $0.lastModified = lastModified }
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder)

        await checkAndDeliver(watcher)
        await checkAndDeliver(watcher)

        let requests = github.transport.recordedRequests
        #expect(requests.map { $0.url!.path } == ["/notifications", "/notifications"])
        #expect(requests[0].value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(requests[0].value(forHTTPHeaderField: "If-Modified-Since") == nil)
        #expect(requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        #expect(requests[1].value(forHTTPHeaderField: "If-Modified-Since") == lastModified)
        #expect(requests.allSatisfy { $0.url == requests[0].url })
        #expect(recorder.batches.isEmpty)
        #expect(watcher.lastError == nil)
    }

    @Test(arguments: [("60", 60), ("120", 120), ("30", 60), (nil, 60), ("soon", 60)] as [(String?, Int)])
    func waitsGitHubsPollIntervalButAtLeastAMinute(header: String?, seconds: Int) async {
        let github = FakeGitHub()
        github.update { $0.pollInterval = header }
        let delay = await checkAndDeliver(watcher(github, notifier: AlertRecorder()))
        #expect(delay == .seconds(seconds))
    }

    @Test func alertsOnlyTheNewCommentWhenAnEditedCommentComesBack() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z")]
            $0.issueComments["acme/widgets#12"] = [issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:05:00Z")]
        }
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder)
        await checkAndDeliver(watcher)

        github.update {
            $0.lastModified = "Sat, 12 Dec 2026 10:07:00 GMT"
            $0.etag = "\"v2\""
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:07:00Z")]
            $0.issueComments["acme/widgets#12"] = [
                issueCommentJSON(1, by: "ana-example", body: "Edited", at: "2026-12-12T10:05:00Z"),
                issueCommentJSON(2, by: "sam-example", at: "2026-12-12T10:07:00Z"),
            ]
        }
        await checkAndDeliver(watcher)

        #expect(recorder.alerts.map(\.id) == ["issue-comment-1", "issue-comment-2"])
    }

    @Test func readsTheTokenOncePerCheck() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [
                threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z"),
                threadJSON(id: "t2", updatedAt: "2026-12-12T10:05:00Z", repo: "acme/gadgets", number: 3),
            ]
        }
        let tokens = CountingTokenProvider()
        let watcher = watcher(github, notifier: AlertRecorder(), tokens: tokens)
        await checkAndDeliver(watcher)
        #expect(tokens.callCount == 1)
        await checkAndDeliver(watcher)
        #expect(tokens.callCount == 2)
        #expect(github.requestedPaths.filter { $0 == "/user" }.count == 1)
    }

    @Test func failuresStayQuietAndTheNextCheckRecovers() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z")]
            $0.issueComments["acme/widgets#12"] = [issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:05:00Z")]
        }
        let tokens = CountingTokenProvider(failure: .notLoggedIn)
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder, tokens: tokens)

        let delay = await checkAndDeliver(watcher)
        #expect(delay == .seconds(60))
        #expect(watcher.lastError == .notLoggedIn)
        #expect(recorder.batches.isEmpty)
        #expect(github.requestedPaths.isEmpty)

        tokens.fail(with: nil)
        await checkAndDeliver(watcher)
        #expect(watcher.lastError == nil)
        #expect(recorder.alerts.map(\.id) == ["issue-comment-1"])
    }

    @Test func aThreadThatFailsIsRetriedWithoutRepeatingTheOthers() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [
                threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z"),
                threadJSON(id: "t2", updatedAt: "2026-12-12T10:05:00Z", repo: "acme/gadgets", number: 3, title: "Add dark mode toggle"),
            ]
            $0.issueComments["acme/widgets#12"] = [issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:05:00Z")]
            $0.issueComments["acme/gadgets#3"] = [issueCommentJSON(2, by: "sam-example", at: "2026-12-12T10:05:00Z", repo: "acme/gadgets", number: 3)]
            $0.failingPaths = ["/repos/acme/gadgets/pulls/3/reviews"]
        }
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder)

        await checkAndDeliver(watcher)
        #expect(recorder.alerts.map(\.id) == ["issue-comment-1"])
        #expect(watcher.lastError != nil)

        github.update { $0.failingPaths = [] }
        await checkAndDeliver(watcher)
        #expect(recorder.alerts.map(\.id) == ["issue-comment-1", "issue-comment-2"])
        #expect(watcher.lastError == nil)
    }

    @Test func manyCommentsInOneCheckAreOneSummaryAndSpeakReadsOnlyIt() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [
                threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z"),
                threadJSON(id: "t2", updatedAt: "2026-12-12T10:05:00Z", repo: "acme/gadgets", number: 3, title: "Add dark mode toggle"),
                threadJSON(id: "t3", reason: "mention", updatedAt: "2026-12-12T10:05:00Z", repo: "acme/docs", number: 40, title: "Update the setup guide"),
            ]
            $0.issueComments["acme/widgets#12"] = [
                issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:01:00Z"),
                issueCommentJSON(2, by: "sam-example", at: "2026-12-12T10:02:00Z"),
            ]
            $0.issueComments["acme/gadgets#3"] = [
                issueCommentJSON(3, by: "lee-example", at: "2026-12-12T10:03:00Z", repo: "acme/gadgets", number: 3),
                issueCommentJSON(4, by: "ana-example", at: "2026-12-12T10:04:00Z", repo: "acme/gadgets", number: 3),
            ]
            $0.issueComments["acme/docs#40"] = [
                issueCommentJSON(5, by: "kim-example", body: "@pat-example please review", at: "2026-12-12T10:05:00Z", repo: "acme/docs", number: 40),
            ]
        }
        let settings = AlertSettings(store: MemoryStore())
        settings.style = .speak
        let center = FakeBannerCenter()
        let speaker = FakeSpeaker()
        let notifier = Notifier(settings: settings, center: center, speaker: speaker, beep: {})

        await checkAndDeliver(watcher(github, notifier: notifier))

        #expect(center.posts.map(\.alert.title) == ["5 new comments on 3 PRs"])
        #expect(center.posts.first?.alert.url == URL(string: "https://github.com/notifications"))
        #expect(speaker.spoken == ["5 new comments on 3 PRs"])
    }

    @Test func anUnansweredPermissionPromptDoesNotHoldUpChecks() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z")]
            $0.issueComments["acme/widgets#12"] = [issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:05:00Z")]
        }
        let notifier = WaitingNotifier()
        let watcher = watcher(github, notifier: notifier)

        await watcher.check()
        github.update { $0.etag = "\"v2\"" }
        await watcher.check()

        #expect(github.requestedPaths.filter { $0 == "/notifications" }.count == 2)
        for _ in 0 ..< 100 where notifier.started == 0 {
            await Task.yield()
        }
        #expect(notifier.started == 1)
        watcher.delivery?.cancel()
    }

    @Test func aCancelledCheckStopsQuietly() async {
        let github = FakeGitHub()
        github.update { $0.cancelledPaths = ["/notifications"] }
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder)

        await checkAndDeliver(watcher)

        #expect(watcher.lastError == nil)
        #expect(watcher.lastCheck == nil)
        #expect(recorder.batches.isEmpty)
    }

    @Test func cancellingMidwayAlertsAboutNothing() async {
        let github = FakeGitHub()
        github.update {
            $0.threads = [
                threadJSON(id: "t1", updatedAt: "2026-12-12T10:05:00Z"),
                threadJSON(id: "t2", updatedAt: "2026-12-12T10:05:00Z", repo: "acme/gadgets", number: 3),
            ]
            $0.issueComments["acme/widgets#12"] = [issueCommentJSON(1, by: "ana-example", at: "2026-12-12T10:05:00Z")]
            $0.cancelledPaths = ["/repos/acme/gadgets/pulls/3/reviews"]
        }
        let recorder = AlertRecorder()
        let watcher = watcher(github, notifier: recorder)

        await checkAndDeliver(watcher)

        #expect(watcher.lastError == nil)
        #expect(recorder.batches.isEmpty)
    }

    @Test func cancellingTheRunLoopStopsIt() async {
        let github = FakeGitHub()
        let clock = TestClock(launch)
        let watcher = CommentWatcher(
            notifier: AlertRecorder(), tokenProvider: CountingTokenProvider(), client: GitHubClient(transport: github.transport),
            now: { clock.now }
        )
        let running = Task { await watcher.run() }
        for _ in 0 ..< 100 where github.requestedPaths.isEmpty {
            await Task.yield()
        }
        running.cancel()
        await running.value

        #expect(github.requestedPaths == ["/notifications"])
        #expect(watcher.lastError == nil)
    }

    @Test func runChecksThenWaitsUntilCancelled() async {
        let github = FakeGitHub()
        github.update { $0.pollInterval = "90" }
        var waits: [Duration] = []
        let clock = TestClock(launch)
        let watcher = CommentWatcher(
            notifier: AlertRecorder(), tokenProvider: CountingTokenProvider(), client: GitHubClient(transport: github.transport),
            now: { clock.now },
            sleep: { duration in
                waits.append(duration)
                if waits.count == 3 { throw CancellationError() }
            }
        )
        await watcher.run()
        #expect(waits == [.seconds(90), .seconds(90), .seconds(90)])
        #expect(github.requestedPaths.count == 3)
    }
}

private final class WaitingNotifier: AlertDelivering {
    private(set) var started = 0

    func deliver(_ alerts: [Alert]) async {
        started += 1
        try? await Task.sleep(for: .seconds(3600))
    }
}
