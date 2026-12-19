import Foundation
import Testing
@testable import Nexus

struct GHCLITests {
    private func cli(
        path: String? = "/usr/bin:/bin",
        executables: Set<String>,
        runner: FakeProcessRunner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("gho_abc\n".utf8))))
    ) -> GHCLI {
        GHCLI(
            environment: path.map { ["PATH": $0] } ?? [:],
            isExecutableFile: { executables.contains($0) },
            runner: runner
        )
    }

    @Test func searchesPathThenHomebrewFolders() {
        let gh = cli(path: "/usr/bin::/opt/homebrew/bin", executables: [])
        #expect(gh.searchDirectories == ["/usr/bin", "/opt/homebrew/bin", "/usr/local/bin"])
    }

    @Test func findsGhOnPath() {
        let gh = cli(path: "/custom/bin", executables: ["/custom/bin/gh", "/opt/homebrew/bin/gh"])
        #expect(gh.executableURL()?.path == "/custom/bin/gh")
    }

    @Test(arguments: ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"])
    func findsGhInHomebrewWithAMinimalPath(location: String) {
        let gh = cli(path: "/usr/bin:/bin", executables: [location])
        #expect(gh.executableURL()?.path == location)
    }

    @Test func findsGhWithNoPathAtAll() {
        let gh = cli(path: nil, executables: ["/usr/local/bin/gh"])
        #expect(gh.executableURL()?.path == "/usr/local/bin/gh")
    }

    @Test func returnsTheTrimmedToken() async throws {
        let runner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("gho_abc\n".utf8))))
        let gh = cli(executables: ["/opt/homebrew/bin/gh"], runner: runner)

        #expect(try await gh.token() == "gho_abc")
        #expect(runner.recordedCalls == [
            .init(executable: URL(fileURLWithPath: "/opt/homebrew/bin/gh"), arguments: ["auth", "token", "--hostname", "github.com"]),
        ])
    }

    @Test func missingGhIsNotInstalled() async {
        let runner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data())))
        let gh = cli(executables: [], runner: runner)
        await #expect(throws: GitHubError.ghNotInstalled) { try await gh.token() }
        #expect(runner.recordedCalls.isEmpty)
    }

    @Test func ghThatWontLaunchIsNotInstalled() async {
        let gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(.failure(CocoaError(.executableNotLoadable))))
        await #expect(throws: GitHubError.ghNotInstalled) { try await gh.token() }
    }

    @Test func ghThatNeverAnswersTimesOutAndIsStopped() async {
        let runner = HangingProcessRunner()
        var gh = GHCLI(
            environment: ["PATH": "/usr/bin"],
            isExecutableFile: { $0 == "/opt/homebrew/bin/gh" },
            runner: runner
        )
        gh.timeout = .milliseconds(100)
        let start = ContinuousClock.now

        await #expect(throws: GitHubError.ghTimedOut) { try await gh.token() }

        #expect(ContinuousClock.now - start < .seconds(5))
        // Cancellation reaches the runner just after the timeout returns.
        for _ in 0 ..< 100 where !runner.wasCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.wasCancelled)
    }

    @Test(arguments: [CancellationError() as any Error, URLError(.cancelled)])
    func cancelledRunnerRethrowsCancellation(error: any Error) async {
        let gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(.failure(error)))
        await #expect(throws: CancellationError.self) { try await gh.token() }
    }

    @Test func cancellingTheCallerStopsGhAndRethrowsCancellation() async {
        let runner = HangingProcessRunner()
        var gh = GHCLI(
            environment: ["PATH": "/usr/bin"],
            isExecutableFile: { $0 == "/opt/homebrew/bin/gh" },
            runner: runner
        )
        gh.timeout = .seconds(60)
        let start = ContinuousClock.now
        let task = Task { try await gh.token() }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }

        #expect(ContinuousClock.now - start < .seconds(5))
        for _ in 0 ..< 100 where !runner.wasCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.wasCancelled)
    }

    @Test func timeoutStopsARealProcess() async {
        let start = ContinuousClock.now
        await #expect(throws: TimeoutError.self) {
            try await withTimeout(.milliseconds(200)) {
                try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], environment: [:])
            }
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func fastOperationsBeatTheTimeout() async throws {
        let value = try await withTimeout(.seconds(10)) { 42 }
        #expect(value == 42)
    }

    @Test func loggedOutGhIsNotLoggedIn() async {
        let gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(.success(ProcessResult(exitCode: 1, standardOutput: Data()))))
        await #expect(throws: GitHubError.notLoggedIn) { try await gh.token() }
    }

    @Test func emptyTokenIsNotLoggedIn() async {
        let gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data(" \n".utf8)))))
        await #expect(throws: GitHubError.notLoggedIn) { try await gh.token() }
    }

    @Test func readsTheLoginFromGhsConfigNotTheToken() async {
        let runner = FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("octocat\n".utf8))))
        let gh = cli(executables: ["/opt/homebrew/bin/gh"], runner: runner)

        #expect(await gh.login() == "octocat")
        #expect(runner.recordedCalls == [
            .init(executable: URL(fileURLWithPath: "/opt/homebrew/bin/gh"), arguments: ["config", "get", "user", "--host", "github.com"]),
        ])
    }

    @Test(arguments: [
        Result<ProcessResult, any Error>.success(ProcessResult(exitCode: 1, standardOutput: Data())),
        .success(ProcessResult(exitCode: 0, standardOutput: Data(" \n".utf8))),
        .failure(CocoaError(.executableNotLoadable)),
    ])
    func noLoginWhenGhCantTell(result: Result<ProcessResult, any Error>) async {
        let gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(result))
        #expect(await gh.login() == nil)
    }

    /// gh then uses that token, whoever its config names.
    @Test(arguments: ["GH_TOKEN", "GITHUB_TOKEN"])
    func noLoginWhenTheEnvironmentHasAToken(variable: String) async {
        var gh = cli(executables: ["/usr/local/bin/gh"], runner: FakeProcessRunner(.success(ProcessResult(exitCode: 0, standardOutput: Data("octocat\n".utf8)))))
        #expect(await gh.login() == "octocat")
        gh.environment[variable] = "secret"
        #expect(await gh.login() == nil)
    }

    @Test func noLoginWithoutGh() async {
        #expect(await cli(executables: []).login() == nil)
    }
}

struct GitHubClientTests {
    private struct Payload: Decodable, Equatable { let value: Int }
    private struct NoVariables: Encodable, Sendable {}

    private func send(_ transport: FakeTransport) async throws -> GraphQLResult<Payload> {
        try await GitHubClient(transport: transport).graphQL("query { value }", variables: NoVariables(), token: "secret")
    }

    private func request(_ transport: FakeTransport) async throws -> Payload {
        try await send(transport).data
    }

    @Test func sendsTheTokenAsABearerHeader() async throws {
        let transport = FakeTransport(json: #"{"data":{"value":1}}"#)
        #expect(try await request(transport) == Payload(value: 1))
        let sent = try #require(transport.recordedRequests.first)
        #expect(sent.url == GitHubClient.graphQLEndpoint)
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "bearer secret")
    }

    @Test func unreachableGitHubIsANetworkError() async {
        let transport = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        await #expect {
            try await request(transport)
        } throws: { error in
            if case .network = error as? GitHubError { true } else { false }
        }
    }

    @Test(arguments: [URLError(.cancelled) as any Error, CancellationError()])
    func cancelledRequestRethrowsCancellation(error: any Error) async {
        let transport = FakeTransport { _ in throw error }
        await #expect(throws: CancellationError.self) { try await request(transport) }
    }

    @Test func rejectedTokenIsNotLoggedIn() async {
        let transport = FakeTransport(status: 401, json: #"{"message":"Bad credentials"}"#)
        await #expect(throws: GitHubError.notLoggedIn) { try await request(transport) }
    }

    @Test func httpErrorIsAnAPIErrorWithGitHubsMessage() async {
        let transport = FakeTransport(status: 403, json: #"{"message":"API rate limit exceeded"}"#)
        await #expect(throws: GitHubError.api("GitHub returned HTTP 403: API rate limit exceeded")) { try await request(transport) }
    }

    @Test func graphQLErrorsWithoutDataAreAnAPIError() async {
        let transport = FakeTransport(json: #"{"data":null,"errors":[{"message":"Something broke"}]}"#)
        await #expect(throws: GitHubError.api("Something broke")) { try await request(transport) }
    }

    @Test func partialDataWithErrorsReturnsTheDataAndKeepsTheMessages() async throws {
        let transport = FakeTransport(json: #"{"data":{"value":7},"errors":[{"message":"SAML enforcement"}]}"#)
        let result = try await send(transport)
        #expect(result.data == Payload(value: 7))
        #expect(result.partialErrors == ["SAML enforcement"])
    }

    @Test func fullSuccessHasNoPartialErrors() async throws {
        let result = try await send(FakeTransport(json: #"{"data":{"value":1}}"#))
        #expect(result.partialErrors.isEmpty)
    }

    @Test func unreadableResponseIsAnAPIError() async {
        let transport = FakeTransport(json: "<html>oops</html>")
        await #expect(throws: GitHubError.api("GitHub sent a response Nexus couldn't read.")) { try await request(transport) }
    }

    @Test func errorKinds() {
        #expect(GitHubError.ghNotInstalled.isNotConnected)
        #expect(GitHubError.notLoggedIn.isNotConnected)
        #expect(!GitHubError.ghTimedOut.isNotConnected)
        #expect(!GitHubError.network("x").isNotConnected)
        #expect(!GitHubError.unavailable(status: 502).isNotConnected)
        #expect(!GitHubError.api("x").isNotConnected)
    }
}

struct GitHubRESTTests {
    private let url = URL(string: "https://api.github.com/notifications")!

    private let sentValidators = CacheValidators(lastModified: "Fri, 11 Dec 2026 09:00:00 GMT", etag: "\"abc\"")

    @Test func sendsTheTokenAndTheConditionalHeaders() async throws {
        let transport = FakeTransport.responses({ _ in
            .init(body: "[]", headers: ["Last-Modified": "Sat, 12 Dec 2026 10:00:00 GMT", "ETag": "\"def\"", "X-Poll-Interval": "60"])
        })
        let response = try await GitHubClient(transport: transport).get(url, token: "secret", validators: sentValidators)

        #expect(response.body == Data("[]".utf8))
        #expect(response.validators == CacheValidators(lastModified: "Sat, 12 Dec 2026 10:00:00 GMT", etag: "\"def\""))
        #expect(response.pollInterval == 60)
        let sent = try #require(transport.recordedRequests.first)
        #expect(sent.httpMethod == "GET")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(sent.value(forHTTPHeaderField: "If-Modified-Since") == "Fri, 11 Dec 2026 09:00:00 GMT")
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
        #expect(sent.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test func notModifiedHasNoBodyAndKeepsTheValidators() async throws {
        let transport = FakeTransport.responses({ _ in .init(body: "", status: 304, headers: ["X-Poll-Interval": "120"]) })
        let response = try await GitHubClient(transport: transport).get(url, token: "t", validators: sentValidators)

        #expect(response.isNotModified)
        #expect(response.validators == sentValidators)
        #expect(response.pollInterval == 120)
    }

    @Test func withoutValidatorsThereAreNoConditionalHeaders() async throws {
        let transport = FakeTransport(json: "[]")
        _ = try await GitHubClient(transport: transport).get(url, token: "t")
        let sent = try #require(transport.recordedRequests.first)
        #expect(sent.value(forHTTPHeaderField: "If-Modified-Since") == nil)
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func cancelledRequestIsACancellationNotANetworkError() async {
        let transport = FakeTransport { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) {
            try await GitHubClient(transport: transport).get(url, token: "t")
        }
    }

    @Test func errorsMatchTheGraphQLClient() async {
        await #expect(throws: GitHubError.notLoggedIn) {
            try await GitHubClient(transport: FakeTransport(status: 401, json: #"{"message":"Bad credentials"}"#)).get(url, token: "t")
        }
        await #expect(throws: GitHubError.api("GitHub returned HTTP 403: API rate limit exceeded")) {
            try await GitHubClient(transport: FakeTransport(status: 403, json: #"{"message":"API rate limit exceeded"}"#)).get(url, token: "t")
        }
        await #expect {
            try await GitHubClient(transport: FakeTransport { _ in throw URLError(.timedOut) }).get(url, token: "t")
        } throws: { error in
            if case .network = error as? GitHubError { true } else { false }
        }
    }
}
