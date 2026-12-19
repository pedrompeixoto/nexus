import Foundation

/// Implementations must never store or log the token.
nonisolated protocol GitHubTokenProviding: Sendable {
    func token() async throws -> String
}

/// The login of the account the token is for, so data saved for one account
/// isn't shown for another. Nil when it can't be told.
nonisolated protocol GitHubAccountProviding: Sendable {
    func login() async -> String?
}

/// Apps launched from the Finder get a minimal `PATH`, so this also looks in
/// the Homebrew folders.
nonisolated struct GHCLI: GitHubTokenProviding, GitHubAccountProviding {
    static let fallbackDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]

    var environment: [String: String] = ProcessInfo.processInfo.environment
    var isExecutableFile: @Sendable (String) -> Bool = {
        FileManager.default.isExecutableFile(atPath: $0)
    }
    var runner: any ProcessRunning = SystemProcessRunner()
    /// `gh auth token` can hang on a keychain prompt or a stuck credential
    /// helper.
    var timeout: Duration = .seconds(10)

    var searchDirectories: [String] {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (path + Self.fallbackDirectories).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func executableURL() -> URL? {
        searchDirectories
            .map { URL(fileURLWithPath: $0).appendingPathComponent("gh") }
            .first { isExecutableFile($0.path) }
    }

    func token() async throws -> String {
        guard let gh = executableURL() else { throw GitHubError.ghNotInstalled }
        let result: ProcessResult
        let runner = runner
        let environment = environment.merging(["GH_NO_UPDATE_NOTIFIER": "1", "GH_PROMPT_DISABLED": "1"]) { $1 }
        do {
            result = try await withTimeout(timeout) {
                try await runner.run(gh, arguments: ["auth", "token", "--hostname", "github.com"], environment: environment)
            }
        } catch {
            if isCancellation(error) || Task.isCancelled { throw CancellationError() }
            if error is TimeoutError { throw GitHubError.ghTimedOut }
            throw GitHubError.ghNotInstalled
        }
        let token = String(decoding: result.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.exitCode == 0, !token.isEmpty else { throw GitHubError.notLoggedIn }
        return token
    }

    /// gh's active account, from its config, so it works offline and doesn't
    /// read the token. Nil when the environment has a token, which gh then
    /// uses instead of that account's.
    func login() async -> String? {
        guard ["GH_TOKEN", "GITHUB_TOKEN"].allSatisfy({ (environment[$0] ?? "").isEmpty }),
              let gh = executableURL()
        else { return nil }
        let runner = runner
        let environment = environment.merging(["GH_NO_UPDATE_NOTIFIER": "1", "GH_PROMPT_DISABLED": "1"]) { $1 }
        guard let result = try? await withTimeout(timeout, operation: {
            try await runner.run(gh, arguments: ["config", "get", "user", "--host", "github.com"], environment: environment)
        }), result.exitCode == 0 else { return nil }
        let login = String(decoding: result.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return login.isEmpty ? nil : login
    }
}
