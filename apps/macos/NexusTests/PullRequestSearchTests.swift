import Foundation
import Testing
@testable import Nexus

struct PullRequestDecodingTests {
    private func decode(_ json: String) throws -> [PullRequest] {
        let response = HTTPURLResponse(url: GitHubClient.graphQLEndpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let page: GraphQLResult<SearchResponse> = try GitHubClient.decode(Data(json.utf8), response: response)
        return page.data.pullRequests
    }

    @Test func decodesASearchResponseIntoRows() throws {
        let json = searchPage(nodes: [
            prNode(id: "PR_1", number: 42, updatedAt: "2026-12-10T08:30:00Z", reviewDecision: "APPROVED", rollup: "SUCCESS"),
            prNode(id: "PR_2", isDraft: true, reviewDecision: "CHANGES_REQUESTED", author: nil, rollup: "FAILURE"),
            "{}",
            prNode(id: "PR_3", reviewDecision: nil, reviewRequests: 1, rollup: nil),
        ])
        let rows = try decode(json)

        #expect(rows.map(\.id) == ["PR_1", "PR_2", "PR_3"])
        let first = rows[0]
        #expect(first.number == 42)
        #expect(first.title == "Title PR_1")
        #expect(first.repository == "acme/app")
        #expect(first.author == "octocat")
        #expect(first.url == URL(string: "https://github.com/acme/app/pull/42"))
        #expect(first.isDraft == false)
        #expect(first.review == .approved)
        #expect(first.checks == .passing)
        #expect(first.updatedAt == ISO8601DateFormatter().date(from: "2026-12-10T08:30:00Z"))

        #expect(rows[1].isDraft)
        #expect(rows[1].author == "ghost")
        #expect(rows[1].review == .changesRequested)
        #expect(rows[1].checks == .failing)

        #expect(rows[2].review == .reviewRequired)
        #expect(rows[2].checks == CheckStatus.none)
    }

    @Test(arguments: [
        ("APPROVED", [String](), 0, ReviewStatus.approved),
        ("CHANGES_REQUESTED", [], 0, .changesRequested),
        ("REVIEW_REQUIRED", [], 0, .reviewRequired),
        (nil, ["APPROVED"], 0, .approved),
        (nil, ["APPROVED", "CHANGES_REQUESTED"], 0, .changesRequested),
        (nil, [], 2, .reviewRequired),
        (nil, [], 0, ReviewStatus.none),
    ] as [(String?, [String], Int, ReviewStatus)])
    func mapsReviewStatus(decision: String?, reviews: [String], pending: Int, expected: ReviewStatus) {
        #expect(ReviewStatus(decision: decision, latestReviewStates: reviews, pendingRequests: pending) == expected)
    }

    @Test(arguments: [
        ("SUCCESS", CheckStatus.passing),
        ("FAILURE", .failing),
        ("ERROR", .failing),
        ("PENDING", .pending),
        ("EXPECTED", .pending),
        (nil, CheckStatus.none),
    ] as [(String?, CheckStatus)])
    func mapsCheckStatus(state: String?, expected: CheckStatus) {
        #expect(CheckStatus(rollupState: state) == expected)
    }
}

struct GitHubPullRequestSearchTests {
    private func search(_ transport: FakeTransport) -> GitHubPullRequestSearch {
        GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))
    }

    @Test func sectionsAskForNewestFirstAndCannotOverlap() {
        #expect(GitHubPullRequestSearch.query(for: .mine) == "is:pr is:open author:@me sort:updated-desc")
        #expect(GitHubPullRequestSearch.query(for: .involved)
            == "is:pr is:open -author:@me (involves:@me OR review-requested:@me) sort:updated-desc")
        #expect(GitHubPullRequestSearch.query(for: .mine, updatedBy: date("2026-12-10T08:30:00Z"))
            == "is:pr is:open author:@me updated:<=2026-12-10T08:30:00Z sort:updated-desc")
    }

    /// The other search types find nothing for a query with OR.
    @Test func usesTheSearchTypeThatUnderstandsOR() {
        #expect(GitHubPullRequestSearch.graphQL.contains("type: ISSUE_ADVANCED"))
    }

    @Test func loadsOnePageAndWhereTheNextStarts() async throws {
        let transport = FakeTransport(json: searchPage(
            nodes: [prNode(id: "p1", updatedAt: "2026-12-10T08:30:00Z"), prNode(id: "p2", updatedAt: "2026-12-09T08:30:00Z")],
            count: 60, hasNextPage: true, endCursor: "CURSOR"
        ))

        let page = try await search(transport).page(of: .mine, from: PullRequestPageStart(), token: "t")

        #expect(page.pullRequests.map(\.id) == ["p1", "p2"])
        #expect(page.matchCount == 60)
        #expect(page.next == PullRequestPageStart(updatedBy: date("2026-12-09T08:30:00Z")))
        #expect(transport.recordedRequests.map(pageSize) == [25])
        #expect(transport.recordedRequests[0].value(forHTTPHeaderField: "Authorization") == "bearer t")
    }

    @Test func startsAPageAtItsUpdateTimeAndCursor() async throws {
        let transport = FakeTransport(json: searchPage(nodes: [prNode(id: "p3")]))
        let start = PullRequestPageStart(updatedBy: date("2026-12-09T08:30:00Z"), cursor: "CURSOR", size: 12)

        let page = try await search(transport).page(of: .involved, from: start, token: "t")

        #expect(page.next == nil)
        let request = transport.recordedRequests[0]
        #expect(searchVariables(of: request).query == GitHubPullRequestSearch.query(for: .involved, updatedBy: start.updatedBy))
        #expect(searchVariables(of: request).after == "CURSOR")
        #expect(pageSize(of: request) == 12)
    }

    @Test(arguments: [[prNode(id: "p1", updatedAt: "2026-12-09T08:30:00Z")], ["null"]])
    func aPageThatGetsNoOlderFollowsGitHubsCursor(nodes: [String]) async throws {
        let transport = FakeTransport(json: searchPage(nodes: nodes, hasNextPage: true, endCursor: "CURSOR"))
        let start = PullRequestPageStart(updatedBy: date("2026-12-09T08:30:00Z"))

        let page = try await search(transport).page(of: .mine, from: start, token: "t")

        #expect(page.next == PullRequestPageStart(updatedBy: start.updatedBy, cursor: "CURSOR"))
    }

    @Test func asksForSmallerPagesWhenGitHubTimesOut() async throws {
        let transport = FakeTransport { request in
            if pageSize(of: request) > 12 { return (Data("<html>502 Bad Gateway</html>".utf8), 502) }
            return (Data(searchPage(nodes: [prNode(id: "p1")], hasNextPage: true, endCursor: "CURSOR").utf8), 200)
        }
        let search = search(transport)

        let first = try await search.page(of: .mine, from: PullRequestPageStart(), token: "t")
        let next = try #require(first.next)
        _ = try await search.page(of: .mine, from: next, token: "t")

        #expect(first.pullRequests.map(\.id) == ["p1"])
        // The next page doesn't wait for another timeout.
        #expect(transport.recordedRequests.map(pageSize) == [25, 12, 12])
    }

    @Test(arguments: [502, 503, 504])
    func givesUpWhenTheSmallestPageFails(status: Int) async {
        let transport = FakeTransport(status: status, json: "<html></html>")
        await #expect(throws: GitHubError.unavailable(status: status)) {
            try await search(transport).page(of: .mine, from: PullRequestPageStart(), token: "t")
        }
        #expect(transport.recordedRequests.map(pageSize) == [25, 12, 6, 5])
    }

    @Test func keepsPartialErrors() async throws {
        let transport = FakeTransport(json: """
            {"data":{"search":{"issueCount":1,"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[null]}},
            "errors":[{"message":"Resource protected by SAML"}]}
            """)
        let page = try await search(transport).page(of: .mine, from: PullRequestPageStart(), token: "t")
        #expect(page.partialErrors == ["Resource protected by SAML"])
        #expect(page.pullRequests.isEmpty)
    }

    @Test func passesOnTokenErrors() async {
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(result: .failure(.notLoggedIn)))
        await #expect(throws: GitHubError.notLoggedIn) { try await search.token() }
    }
}
