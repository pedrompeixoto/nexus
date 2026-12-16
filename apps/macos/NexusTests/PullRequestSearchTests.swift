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
    @Test func loadsAllThreeSearchesWithOneToken() async throws {
        let transport = FakeTransport { request in
            let (query, _) = searchVariables(of: request)
            let nodes: [String] = switch query {
            case GitHubPullRequestSearch.mineQuery: [prNode(id: "mine")]
            case GitHubPullRequestSearch.involvedQuery: [prNode(id: "shared", updatedAt: "2026-12-01T00:00:00Z")]
            case GitHubPullRequestSearch.reviewRequestedQuery:
                [prNode(id: "shared", updatedAt: "2026-12-01T00:00:00Z"), prNode(id: "requested", updatedAt: "2026-12-02T00:00:00Z")]
            default: []
            }
            return (Data(searchPage(nodes: nodes).utf8), 200)
        }
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        let load = try await search.load()
        let sections = load.sections

        #expect(load.partialErrors.isEmpty)
        #expect(sections.mine.map(\.id) == ["mine"])
        #expect(sections.involved.map(\.id) == ["requested", "shared"])
        #expect(transport.recordedRequests.count == 3)
        #expect(transport.recordedRequests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "bearer test-token" })
    }

    @Test func followsPages() async throws {
        let transport = FakeTransport { request in
            let (_, after) = searchVariables(of: request)
            let page = after == nil
                ? searchPage(nodes: [prNode(id: "p1")], hasNextPage: true, endCursor: "CURSOR")
                : searchPage(nodes: [prNode(id: "p2")])
            return (Data(page.utf8), 200)
        }
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        let results = try await search.search("is:pr", token: "t")

        #expect(results.pullRequests.map(\.id) == ["p1", "p2"])
        #expect(transport.recordedRequests.map { searchVariables(of: $0).after } == [nil, "CURSOR"])
    }

    @Test func asksForSmallerPagesWhenGitHubTimesOut() async throws {
        let transport = FakeTransport { request in
            if pageSize(of: request) > 12 { return (Data("<html>502 Bad Gateway</html>".utf8), 502) }
            let page = searchVariables(of: request).after == nil
                ? searchPage(nodes: [prNode(id: "p1")], hasNextPage: true, endCursor: "CURSOR")
                : searchPage(nodes: [prNode(id: "p2")])
            return (Data(page.utf8), 200)
        }
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        let results = try await search.search("is:pr", token: "t")

        #expect(results.pullRequests.map(\.id) == ["p1", "p2"])
        #expect(transport.recordedRequests.map(pageSize) == [25, 12, 12])
        #expect(transport.recordedRequests.map { searchVariables(of: $0).after } == [nil, nil, "CURSOR"])
    }

    @Test(arguments: [502, 503, 504])
    func givesUpWhenTheSmallestPageFails(status: Int) async {
        let transport = FakeTransport(status: status, json: "<html></html>")
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        await #expect(throws: GitHubError.unavailable(status: status)) { try await search.search("is:pr", token: "t") }
        #expect(transport.recordedRequests.map(pageSize) == [25, 12, 6, 5])
    }

    @Test func stopsAtGitHubsResultLimit() async throws {
        let transport = FakeTransport(json: searchPage(nodes: [], hasNextPage: true, endCursor: "CURSOR"))
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        _ = try await search.search("is:pr", token: "t")

        #expect(transport.recordedRequests.count == 40)
    }

    @Test func keepsPartialErrorsFromEverySearchWithoutDuplicates() async throws {
        let transport = FakeTransport { request in
            let (query, _) = searchVariables(of: request)
            let saml = #""errors":[{"message":"Resource protected by SAML"}]"#
            let body: String = switch query {
            case GitHubPullRequestSearch.mineQuery:
                #"{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}},"# + saml + "}"
            case GitHubPullRequestSearch.involvedQuery:
                #"{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}},"#
                    + #""errors":[{"message":"Resource protected by SAML"},{"message":"Other"}]}"#
            default:
                searchPage(nodes: [prNode(id: "ok")])
            }
            return (Data(body.utf8), 200)
        }
        let search = GitHubPullRequestSearch(tokenProvider: FakeTokenProvider(), client: GitHubClient(transport: transport))

        let load = try await search.load()

        #expect(load.partialErrors == ["Resource protected by SAML", "Other"])
        #expect(load.sections.involved.map(\.id) == ["ok"])
    }

    @Test func passesOnTokenErrors() async {
        let transport = FakeTransport(json: searchPage(nodes: []))
        let search = GitHubPullRequestSearch(
            tokenProvider: FakeTokenProvider(result: .failure(.notLoggedIn)),
            client: GitHubClient(transport: transport)
        )
        await #expect(throws: GitHubError.notLoggedIn) { try await search.load() }
        #expect(transport.recordedRequests.isEmpty)
    }
}
