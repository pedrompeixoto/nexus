import Foundation
import Synchronization
import Testing
@testable import Nexus

final class FakeReviewComments: ReviewCommenting {
    struct Post: Equatable {
        let body: String
        let place: CommentPlace
    }

    static let url = URL(string: "https://github.com/o/r/pull/1#discussion_r1")!

    private let state: Mutex<(changes: Result<ReviewedChanges, GitHubError>, failure: GitHubError?, posts: [Post], checks: Int)>

    init(changes: ReviewedChanges, failure: GitHubError? = nil) {
        state = Mutex((.success(changes), failure, [], 0))
    }

    var posts: [Post] { state.withLock { $0.posts } }
    var checks: Int { state.withLock { $0.checks } }
    func fail(with error: GitHubError?) { state.withLock { $0.failure = error } }
    func failChanges(with error: GitHubError) { state.withLock { $0.changes = .failure(error) } }

    func changes(of target: ReviewTarget) async throws -> ReviewedChanges {
        try state.withLock { state in
            state.checks += 1
            return state.changes
        }.get()
    }

    func post(_ body: String, at place: CommentPlace, of target: ReviewTarget) async throws -> URL {
        try state.withLock { state in
            state.posts.append(Post(body: body, place: place))
            if let failure = state.failure { throw failure }
        }
        return Self.url
    }
}

@MainActor enum DraftReplyFixtures {
    static var drafts: [ReviewFinding] {
        [
            ReviewFinding(
                file: "Sources/Sync/PageLoader.swift", line: 43, problem: "The last page is dropped when the total is a multiple of the page size, so the list ends early.",
                reply: "With exactly 50 rows and 25 per page, this stops after the first page.\n\nCould we compare with `<=` here, and add a test for a full last page?"
            ),
            ReviewFinding(
                file: "Sources/Sync/PageLoader.swift", line: 90, severity: .minor, problem: "The retry delay is in milliseconds, but the name says seconds.",
                reply: "Could we rename this to `retryMilliseconds`?"
            ),
            ReviewFinding(file: "README.md", line: 3, problem: "The setup steps still name the old command.", reply: "This should say `mise run dev` now."),
        ]
    }

    static var handled: [ReviewFinding] {
        var findings = drafts
        findings[0].status = .posted(FakeReviewComments.url)
        findings[1].status = .skipped
        findings[2].postError = "GitHub returned an error. GitHub returned HTTP 422: line must be part of the diff"
        return findings
    }

    static func changes(head: String = "abc") -> ReviewedChanges {
        ReviewedChanges(headSHA: head, lines: ["Sources/Sync/PageLoader.swift": Set(40 ... 50)])
    }

    static func reviews(_ findings: [ReviewFinding]) -> ReviewsModel {
        var review = ReviewFixtures.review(.ready)
        review.findings = findings
        return ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake(), showing: [review])
    }
}

struct ReviewFindingTests {
    @Test func readsTheAgentsDrafts() throws {
        let json = #"{"result":"","structured_output":{"findings":[{"file":"/w/a/b.swift","line":4,"severity":"minor","problem":"P","reply":"R"},{"severity":"important","problem":"Q","reply":"S"}]}}"#
        let findings = try #require(ReviewFinding.drafts(from: Data(json.utf8), worktree: "/w"))
        #expect(findings.map(\.location) == ["a/b.swift:4", nil])
        #expect(findings.map(\.severity) == [.minor, .important])
        #expect(findings.map(\.reply) == ["R", "S"])
        #expect(ReviewFinding.drafts(from: Data(#"{"structured_output":{"findings":[]}}"#.utf8), worktree: "/w") == [])
        #expect(ReviewFinding.drafts(from: Data(#"{"result":"Sorry"}"#.utf8), worktree: "/w") == nil)
    }

    @Test func readsTheListCodeReviewEndsWith() {
        let text = """
            ```json
            [
              {"file": "./a.sh", "line": 43, "summary": "Skips `[ok]` tests.", "failure_scenario": "A docs PR.", "severity": "important"},
              {"file": "b.sh", "line": 0, "summary": "Typo.", "severity": "nit"}
            ]
            ```
            """
        let findings = ReviewFinding.drafts(fromReview: text, worktree: "/w")
        #expect(findings.map(\.location) == ["a.sh:43", "b.sh"])
        #expect(findings.map(\.severity) == [.important, .minor])
        #expect(findings.map(\.reply) == ["Skips `[ok]` tests.\n\nA docs PR.", "Typo."])
        #expect(ReviewFinding.drafts(fromReview: "[]", worktree: "/w").isEmpty)
    }

    @Test func aReviewInPlainTextIsOneDraft() {
        let findings = ReviewFinding.drafts(fromReview: "\nLooks good [mostly].\n", worktree: "/w")
        #expect(findings.map(\.reply) == ["Looks good [mostly]."])
        #expect(findings.first?.location == nil)
        #expect(ReviewFinding.drafts(fromReview: " \n", worktree: "/w").isEmpty)
    }

    @Test func findsTheLinesThatCanHaveComments() {
        let patch = """
            @@ -1,3 +1,4 @@ struct A {
             one
            -two
            +2
            +2.5
             three
            @@ -20 +21,2 @@
            -old
            +new
            +++x
            \\ No newline at end of file
            """
        #expect(ReviewedChanges.lines(inPatch: patch) == [1, 2, 3, 4, 21, 22])
        #expect(ReviewedChanges.lines(inPatch: "").isEmpty)
    }

    @Test func commentsAsCloseToTheLineAsGitHubAllows() {
        let changes = ReviewedChanges(headSHA: "abc", lines: ["a.swift": [4]])
        var finding = ReviewFinding(file: "a.swift", line: 4, problem: "", reply: " Fix it.\n")
        #expect(changes.place(for: finding) == .line(path: "a.swift", line: 4))
        #expect(finding.comment(at: changes.place(for: finding)) == "Fix it.")
        finding.commentsOnPullRequest = true
        #expect(changes.place(for: finding) == .pullRequest)

        let otherLine = ReviewFinding(file: "a.swift", line: 9, problem: "", reply: "Fix it.")
        #expect(changes.place(for: otherLine) == .file(path: "a.swift"))
        #expect(otherLine.comment(at: .file(path: "a.swift")) == "`a.swift:9`\n\nFix it.")
        #expect(otherLine.placeDescription(.file(path: "a.swift")).hasSuffix("It starts with a.swift:9."))

        let otherFile = ReviewFinding(file: "b.swift", line: 9, problem: "", reply: "Fix it.")
        #expect(changes.place(for: otherFile) == .pullRequest)
        #expect(otherFile.comment(at: .pullRequest) == "`b.swift:9`\n\nFix it.")
        #expect(ReviewFinding(problem: "", reply: "All good.").comment(at: .pullRequest) == "All good.")
    }
}

struct GitHubReviewCommentsTests {
    private let target = ReviewTarget(repository: "acme/app", number: 7, url: URL(string: "https://github.com/acme/app/pull/7")!, headSHA: "abc")

    private func comments(_ transport: FakeTransport) -> GitHubReviewComments {
        GitHubReviewComments(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))
    }

    @Test func readsTheDiffOfTheReviewedCommit() async throws {
        let transport = FakeTransport { request in
            switch request.url?.path() {
            case "/repos/acme/app/pulls/7": (Data(#"{"head":{"sha":"new"},"base":{"sha":"base"}}"#.utf8), 200)
            case "/repos/acme/app/compare/base...abc":
                (Data(#"{"files":[{"filename":"a.swift","patch":"@@ -0,0 +1,2 @@\n+a\n+b"},{"filename":"a.png"}]}"#.utf8), 200)
            default: (Data(#"{"message":"Not Found"}"#.utf8), 404)
            }
        }
        #expect(try await comments(transport).changes(of: target) == ReviewedChanges(headSHA: "new", lines: ["a.swift": [1, 2], "a.png": []]))
    }

    @Test func aCommitThatIsGoneLeavesThePullRequestItself() async throws {
        let transport = FakeTransport { request in
            request.url?.path() == "/repos/acme/app/pulls/7"
                ? (Data(#"{"head":{"sha":"new"},"base":{"sha":"base"}}"#.utf8), 200) : (Data(#"{"message":"Not Found"}"#.utf8), 404)
        }
        #expect(try await comments(transport).changes(of: target) == ReviewedChanges(headSHA: "new", lines: [:]))
    }

    @Test(arguments: [
        (CommentPlace.line(path: "a.swift", line: 4), "/repos/acme/app/pulls/7/comments", ["body", "commit_id", "path", "line", "side"]),
        (.file(path: "a.swift"), "/repos/acme/app/pulls/7/comments", ["body", "commit_id", "path", "subject_type"]),
        (.pullRequest, "/repos/acme/app/issues/7/comments", ["body"]),
    ])
    func postsInTheRightPlace(place: CommentPlace, path: String, fields: [String]) async throws {
        let transport = FakeTransport(status: 201, json: #"{"html_url":"https://github.com/acme/app/pull/7#discussion_r1"}"#)
        let url = try await comments(transport).post("Fix it.", at: place, of: target)
        #expect(url.fragment() == "discussion_r1")
        let request = try #require(transport.recordedRequests.first)
        #expect(transport.recordedRequests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == path)
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(body.keys) == Set(fields))
        #expect(body["body"] as? String == "Fix it.")
    }

    @Test func saysWhatGitHubDidntTake() async throws {
        let transport = FakeTransport(status: 422, json: #"{"message":"Validation Failed","errors":[{"message":"line must be part of the diff"}]}"#)
        await #expect(throws: GitHubError.api("GitHub returned HTTP 422: line must be part of the diff")) {
            try await comments(transport).post("Fix it.", at: .pullRequest, of: target)
        }
    }
}

@MainActor struct DraftRepliesModelTests {
    private let github = FakeReviewComments(changes: DraftReplyFixtures.changes())

    private func model(_ findings: [ReviewFinding] = DraftReplyFixtures.drafts) -> DraftRepliesModel {
        DraftRepliesModel(reviews: DraftReplyFixtures.reviews(findings), id: "p", github: github)
    }

    @Test func postsTheEditedTextOnceAndSelectsTheNext() async throws {
        let model = model()
        await model.load()
        let id = try #require(model.selection)
        #expect(id == model.findings[0].id)
        model.edit(id, reply: "My own words.")
        model.post(id)
        #expect(model.findings[0].status == .posting)
        #expect(model.selection == model.findings[1].id)
        // Neither a second press nor an edit does anything now.
        model.post(id)
        model.edit(id, reply: "Too late.")
        await model.settle()
        model.post(id)
        await model.settle()
        #expect(github.posts == [.init(body: "My own words.", place: .line(path: "Sources/Sync/PageLoader.swift", line: 43))])
        #expect(model.findings[0].status == .posted(FakeReviewComments.url))
        #expect(model.findings[0].reply == "My own words.")
    }

    @Test func postsNothingBeforeItKnowsWhereOrWithoutText() async {
        let model = model()
        let id = model.findings[0].id
        model.post(id)
        github.failChanges(with: .network("Offline"))
        await model.load()
        #expect(model.error == .network("Offline"))
        model.post(id)
        #expect(model.findings[0].status == .draft)
        #expect(github.posts.isEmpty)

        let blank = self.model()
        blank.edit(blank.findings[0].id, reply: " \n")
        #expect(!blank.findings[0].canPost)
    }

    @Test func aFailedPostKeepsTheTextAndCanGoOnThePullRequest() async {
        let model = model()
        await model.load()
        let id = model.findings[0].id
        model.edit(id, reply: "My own words.")
        github.fail(with: .api("GitHub returned HTTP 422: line must be part of the diff"))
        model.post(id)
        await model.settle()
        #expect(model.findings[0].status == .draft)
        #expect(model.findings[0].reply == "My own words.")
        #expect(model.findings[0].postError?.contains("line must be part of the diff") == true)
        #expect(model.findings[0].postError?.contains("may be there") == false)

        github.fail(with: nil)
        model.postOnPullRequest(id)
        await model.settle()
        #expect(github.posts.last == .init(body: "`Sources/Sync/PageLoader.swift:43`\n\nMy own words.", place: .pullRequest))
        #expect(model.findings[0].postError == nil)
        #expect(model.findings[0].reply == github.posts.last?.body)
    }

    @Test func aLostAnswerSaysTheCommentMayBeThere() async {
        let model = model()
        await model.load()
        github.fail(with: .network("Timed out"))
        model.post(model.findings[0].id)
        await model.settle()
        #expect(model.findings[0].postError?.contains("may be there") == true)
    }

    @Test func skippingPostsNothingAndCanBeUndone() async {
        let model = model()
        await model.load()
        let ids = model.findings.map(\.id)
        model.toggleSkipped(ids[0])
        model.toggleSkipped(ids[1])
        #expect(model.findings.map(\.status) == [.skipped, .skipped, .draft])
        #expect(model.selection == ids[2])
        model.post(ids[0])
        model.undoSkip()
        #expect(model.findings.map(\.status) == [.skipped, .draft, .draft])
        #expect(model.selection == ids[1])
        model.toggleSkipped(ids[0])
        model.undoSkip()
        #expect(model.findings.allSatisfy { $0.status == .draft })
        await model.settle()
        #expect(github.posts.isEmpty)
    }

    @Test func saysWhenThePullRequestMovedOn() async {
        let model = model()
        #expect(!model.hasNewCommits)
        await model.load()
        #expect(!model.hasNewCommits)
        let moved = DraftRepliesModel(
            reviews: DraftReplyFixtures.reviews(DraftReplyFixtures.drafts), id: "p",
            github: FakeReviewComments(changes: DraftReplyFixtures.changes(head: "new"))
        )
        await moved.load()
        #expect(moved.hasNewCommits)
    }
}
