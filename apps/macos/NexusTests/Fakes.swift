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

final class FakeLoader: PullRequestLoading {
    private let results: Mutex<[Result<PullRequestLoad, GitHubError>]>

    init(_ results: [Result<PullRequestLoad, GitHubError>]) {
        self.results = Mutex(results)
    }

    func load() async throws -> PullRequestLoad {
        try results.withLock { $0.removeFirst() }.get()
    }
}

final class AnyErrorLoader: PullRequestLoading {
    private let results: Mutex<[Result<PullRequestLoad, any Error>]>

    init(_ results: [Result<PullRequestLoad, any Error>]) {
        self.results = Mutex(results)
    }

    func load() async throws -> PullRequestLoad {
        try results.withLock { $0.removeFirst() }.get()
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
        review: .reviewRequired,
        checks: .passing,
        updatedAt: Date(timeIntervalSince1970: updated)
    )
}

func searchPage(nodes: [String], hasNextPage: Bool = false, endCursor: String? = nil) -> String {
    let cursor = endCursor.map { "\"\($0)\"" } ?? "null"
    return """
        {"data":{"search":{"pageInfo":{"hasNextPage":\(hasNextPage),"endCursor":\(cursor)},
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
