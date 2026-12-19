import Foundation
import Synchronization
@testable import Nexus

final class FakeProcessRunner: ProcessRunning {
    struct Call: Equatable {
        let executable: URL
        let arguments: [String]
    }

    private let result: Result<ProcessResult, any Error>
    private let calls = Mutex<[Call]>([])

    init(_ result: Result<ProcessResult, any Error>) {
        self.result = result
    }

    var recordedCalls: [Call] { calls.withLock { $0 } }

    func run(_ executable: URL, arguments: [String], environment: [String: String]) async throws -> ProcessResult {
        calls.withLock { $0.append(Call(executable: executable, arguments: arguments)) }
        return try result.get()
    }
}

final class FakeTransport: HTTPTransport {
    struct Response {
        var body: String
        var status = 200
        var headers: [String: String] = [:]
    }

    private let respond: @Sendable (URLRequest) throws -> Response
    private let requests = Mutex<[URLRequest]>([])

    init(respond: @escaping @Sendable (URLRequest) throws -> (Data, Int)) {
        self.respond = { request in
            let (data, status) = try respond(request)
            return Response(body: String(decoding: data, as: UTF8.self), status: status)
        }
    }

    private init(replying respond: @escaping @Sendable (URLRequest) throws -> Response) {
        self.respond = respond
    }

    static func responses(_ respond: @escaping @Sendable (URLRequest) throws -> Response) -> FakeTransport {
        FakeTransport(replying: respond)
    }

    convenience init(status: Int = 200, json: String) {
        self.init { _ in (Data(json.utf8), status) }
    }

    var recordedRequests: [URLRequest] { requests.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withLock { $0.append(request) }
        let reply = try respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        return (Data(reply.body.utf8), response)
    }
}

struct FakeTokenProvider: GitHubTokenProviding {
    var result: Result<String, GitHubError> = .success("test-token")

    func token() async throws -> String {
        try result.get()
    }
}

/// Pages through pull requests as GitHub does, and can fail, or hold a page
/// until the test lets it go.
final class FakeLoader: PullRequestLoading {
    struct Request: Equatable {
        let section: PullRequestSection
        let start: PullRequestPageStart
    }

    struct Search: Hashable {
        let section: PullRequestSection
        let text: String
    }

    private struct State {
        var pullRequests: [PullRequestSection: [PullRequest]]
        var searches: [Search] = []
        var holdsSearches = false
        var partialErrors: [String] = []
        var tokenFailure: (any Error)?
        var failures: [PullRequestSection: any Error] = [:]
        var held: Set<PullRequestSection> = []
        var requests: [Request] = []
        var login: String? = "octocat"
        var statuses: [PullRequest.ID: PullRequestStatus] = [:]
        var statusFailure: (any Error)?
        var holdsStatuses = false
        var holdsToken = false
        var statusRequests: [[PullRequest.ID]] = []
    }

    /// What a pull request's status is when the test doesn't say.
    static let defaultStatus = PullRequestStatus(review: .reviewRequired, checks: .passing)

    private let state: Mutex<State>
    private let pageSize: Int

    init(
        mine: [PullRequest] = [],
        involved: [PullRequest] = [],
        statuses: [PullRequest.ID: PullRequestStatus] = [:],
        pageSize: Int = 25
    ) {
        state = Mutex(State(pullRequests: [.mine: mine, .involved: involved], statuses: statuses))
        self.pageSize = pageSize
    }

    var statusRequests: [[PullRequest.ID]] { state.withLock { $0.statusRequests } }

    func setLogin(_ login: String?) { state.withLock { $0.login = login } }
    func setStatus(_ status: PullRequestStatus, of id: PullRequest.ID) { state.withLock { $0.statuses[id] = status } }
    func failStatuses(with error: (any Error)?) { state.withLock { $0.statusFailure = error } }
    func holdToken() { state.withLock { $0.holdsToken = true } }
    func releaseToken() { state.withLock { $0.holdsToken = false } }
    func holdStatuses() { state.withLock { $0.holdsStatuses = true } }
    func releaseStatuses() { state.withLock { $0.holdsStatuses = false } }

    func login() async -> String? {
        state.withLock { $0.login }
    }

    func statuses(of ids: [PullRequest.ID], token: String) async throws -> [PullRequest.ID: PullRequestStatus] {
        state.withLock { $0.statusRequests.append(ids) }
        while state.withLock({ $0.holdsStatuses }) { try await Task.sleep(for: .milliseconds(1)) }
        if let error = state.withLock({ $0.statusFailure }) { throw error }
        let known = state.withLock { $0.statuses }
        return Dictionary(uniqueKeysWithValues: ids.map { ($0, known[$0] ?? Self.defaultStatus) })
    }

    var requests: [Request] { state.withLock { $0.requests } }
    var searches: [Search] { state.withLock { $0.searches } }
    func holdSearches() { state.withLock { $0.holdsSearches = true } }
    func releaseSearches() { state.withLock { $0.holdsSearches = false } }

    func requestCount(_ section: PullRequestSection) -> Int {
        requests.count { $0.section == section }
    }

    func set(_ section: PullRequestSection, _ pullRequests: [PullRequest]) {
        state.withLock { $0.pullRequests[section] = pullRequests }
    }

    func setPartialErrors(_ errors: [String]) { state.withLock { $0.partialErrors = errors } }
    func failToken(with error: (any Error)?) { state.withLock { $0.tokenFailure = error } }
    func fail(_ section: PullRequestSection, with error: (any Error)?) { state.withLock { $0.failures[section] = error } }
    func hold(_ section: PullRequestSection) { state.withLock { _ = $0.held.insert(section) } }
    func release(_ section: PullRequestSection) { state.withLock { _ = $0.held.remove(section) } }

    /// Fails the requests that are held, and the ones after them.
    func failHeld(_ section: PullRequestSection, with error: any Error) {
        state.withLock {
            $0.failures[section] = error
            $0.held.remove(section)
        }
    }

    func token() async throws -> String {
        while state.withLock({ $0.holdsToken }) { try await Task.sleep(for: .milliseconds(1)) }
        if let error = state.withLock({ $0.tokenFailure }) { throw error }
        return "test-token"
    }

    /// Finds pull requests as GitHub does, by whole words in the title, or by number.
    func matches(_ text: String, in section: PullRequestSection, token: String) async throws -> [PullRequest] {
        let (pullRequests, failure) = state.withLock { state in
            state.searches.append(Search(section: section, text: text))
            return (state.pullRequests[section] ?? [], state.failures[section])
        }
        while state.withLock({ $0.holdsSearches }) { try await Task.sleep(for: .milliseconds(1)) }
        if let failure { throw failure }
        let terms = text.split(separator: " ").filter { $0 != "in:title" }.map { $0.filter { $0 != "\"" }.lowercased() }
        return Array(PullRequestList.sortedByUpdate(pullRequests).filter { pr in
            let words = Set(pr.title.lowercased().split(separator: " ").map(String.init) + [String(pr.number)])
            return words.isSuperset(of: terms)
        }.prefix(25))
    }

    func page(of section: PullRequestSection, from start: PullRequestPageStart, token: String) async throws -> PullRequestPage {
        // Answers with what GitHub had when the request arrived, however late.
        let (result, partialErrors) = state.withLock { state in
            state.requests.append(Request(section: section, start: start))
            let failure = state.failures[section]
            return (failure.map { .failure($0) } ?? Result.success(state.pullRequests[section] ?? []), state.partialErrors)
        }
        let wasHeld = state.withLock { $0.held.contains(section) }
        while state.withLock({ $0.held.contains(section) }) { try await Task.sleep(for: .milliseconds(1)) }
        if wasHeld, let error = state.withLock({ $0.failures[section] }) { throw error }

        let matches = PullRequestList.sortedByUpdate(try result.get())
            .filter { $0.updatedAt <= start.updatedBy ?? .distantFuture }
        let offset = start.cursor.flatMap { Int($0) } ?? 0
        let rows = Array(matches.dropFirst(offset).prefix(pageSize))
        var next: PullRequestPageStart?
        if offset + rows.count < matches.count, let oldest = rows.last?.updatedAt {
            next = oldest < start.updatedBy ?? .distantFuture
                ? PullRequestPageStart(updatedBy: oldest)
                : PullRequestPageStart(updatedBy: start.updatedBy, cursor: "\(offset + rows.count)")
        }
        return PullRequestPage(start: start, pullRequests: rows, matchCount: matches.count, next: next, partialErrors: partialErrors)
    }
}

final class HangingProcessRunner: ProcessRunning {
    private let cancelled = Mutex(false)

    var wasCancelled: Bool { cancelled.withLock { $0 } }

    func run(_ executable: URL, arguments: [String], environment: [String: String]) async throws -> ProcessResult {
        do {
            try await Task.sleep(for: .seconds(3600))
        } catch {
            cancelled.withLock { $0 = true }
            throw error
        }
        return ProcessResult(exitCode: 0, standardOutput: Data())
    }
}

func searchVariables(of request: URLRequest) -> (query: String, after: String?) {
    struct Body: Decodable {
        struct Variables: Decodable {
            let query: String
            let after: String?
        }

        let variables: Variables
    }
    let body = try! JSONDecoder().decode(Body.self, from: request.httpBody!)
    return (body.variables.query, body.variables.after)
}

func pageSize(of request: URLRequest) -> Int {
    struct Body: Decodable {
        struct Variables: Decodable { let first: Int }

        let variables: Variables
    }
    return try! JSONDecoder().decode(Body.self, from: request.httpBody!).variables.first
}

func makePullRequest(
    _ id: String,
    updated: TimeInterval,
    title: String = "A change",
    author: String = "someone"
) -> PullRequest {
    PullRequest(
        id: id,
        number: 1,
        title: title,
        url: URL(string: "https://github.com/o/r/pull/1")!,
        repository: "o/r",
        author: author,
        isDraft: false,
        updatedAt: Date(timeIntervalSince1970: updated)
    )
}

/// `count` pull requests, the first one updated last.
func makePullRequests(_ prefix: String, _ count: Int, newest: TimeInterval = 10000) -> [PullRequest] {
    (0 ..< count).map { makePullRequest("\(prefix)\($0)", updated: newest - TimeInterval($0), title: "\(prefix)\($0)") }
}

func searchPage(nodes: [String], count: Int? = nil, hasNextPage: Bool = false, endCursor: String? = nil) -> String {
    let cursor = endCursor.map { "\"\($0)\"" } ?? "null"
    return """
        {"data":{"search":{"issueCount":\(count ?? nodes.count),"pageInfo":{"hasNextPage":\(hasNextPage),"endCursor":\(cursor)},
        "nodes":[\(nodes.joined(separator: ","))]}}}
        """
}

func prNode(
    id: String,
    number: Int = 1,
    updatedAt: String = "2026-12-01T10:00:00Z",
    isDraft: Bool = false,
    reviewDecision: String? = nil,
    author: String? = "octocat",
    reviewRequests: Int = 0,
    latestReviews: [String] = [],
    rollup: String? = nil
) -> String {
    let decision = reviewDecision.map { "\"\($0)\"" } ?? "null"
    let authorJSON = author.map { "{\"login\":\"\($0)\"}" } ?? "null"
    let reviews = latestReviews.map { "{\"state\":\"\($0)\"}" }.joined(separator: ",")
    let rollupJSON = rollup.map { "{\"state\":\"\($0)\"}" } ?? "null"
    return """
        {"id":"\(id)","number":\(number),"title":"Title \(id)","url":"https://github.com/acme/app/pull/\(number)",
        "isDraft":\(isDraft),"updatedAt":"\(updatedAt)","reviewDecision":\(decision),"author":\(authorJSON),
        "repository":{"nameWithOwner":"acme/app"},"reviewRequests":{"totalCount":\(reviewRequests)},
        "latestOpinionatedReviews":{"nodes":[\(reviews)]},
        "commits":{"nodes":[{"commit":{"statusCheckRollup":\(rollupJSON)}}]}}
        """
}

final class CountingTokenProvider: GitHubTokenProviding {
    private let calls = Mutex(0)
    private let failure: Mutex<GitHubError?>

    init(failure: GitHubError? = nil) {
        self.failure = Mutex(failure)
    }

    var callCount: Int { calls.withLock { $0 } }

    func fail(with error: GitHubError?) {
        failure.withLock { $0 = error }
    }

    func token() async throws -> String {
        calls.withLock { $0 += 1 }
        if let error = failure.withLock({ $0 }) { throw error }
        return "test-token"
    }
}

final class FakeBannerCenter: BannerCenter {
    struct Post: Equatable {
        let alert: Alert
        let withSound: Bool
    }

    var current: BannerSettings
    var afterRequest: NotificationPermission = .allowed
    var postError: (any Error)?
    private(set) var posts: [Post] = []
    private(set) var requestCount = 0

    init(_ permission: NotificationPermission = .allowed, playsSound: Bool = true) {
        current = BannerSettings(permission: permission, playsSound: playsSound)
    }

    func settings() async -> BannerSettings { current }

    func requestPermission() async {
        requestCount += 1
        current.permission = afterRequest
    }

    func post(_ alert: Alert, withSound: Bool) async throws {
        if let postError { throw postError }
        posts.append(Post(alert: alert, withSound: withSound))
    }
}

final class FakeSpeaker: Speaking {
    private(set) var spoken: [String] = []
    func speak(_ text: String) { spoken.append(text) }
}

final class AlertRecorder: AlertDelivering {
    private(set) var batches: [[Alert]] = []
    var alerts: [Alert] { batches.flatMap { $0 } }

    func deliver(_ alerts: [Alert]) async {
        if !alerts.isEmpty { batches.append(alerts) }
    }
}

final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

func date(_ iso: String) -> Date {
    try! Date(iso, strategy: .iso8601)
}

final class MemoryStore: SettingsStore, @unchecked Sendable {
    private var values: [String: Any] = [:]

    func string(forKey key: String) -> String? { values[key] as? String }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

extension TerminalSettings {
    /// Doesn't depend on the Mac the tests run on.
    static func fake(installed: [TerminalApp] = [.terminal], store: any SettingsStore = MemoryStore()) -> TerminalSettings {
        TerminalSettings(store: store, isInstalled: installed.contains)
    }
}

/// Keeps saved lists in memory, by account.
final class FakePullRequestCache: PullRequestStoring {
    private let saved = Mutex<[String: PullRequestSnapshot]>([:])

    init(_ snapshots: [String: PullRequestSnapshot] = [:]) {
        saved.withLock { $0 = snapshots }
    }

    func snapshot(for login: String) -> PullRequestSnapshot? { saved.withLock { $0[login] } }

    func load(for login: String) -> PullRequestSnapshot? { snapshot(for: login) }

    func save(_ snapshot: PullRequestSnapshot, for login: String) {
        saved.withLock { $0[login] = snapshot }
    }
}
