import Foundation

/// Gives a GitHub token for the current session. Nexus never stores it.
nonisolated protocol GitHubTokenProviding: Sendable {
    func token() async throws -> String
}

/// Reads the GitHub token from the `gh` CLI's login with `gh auth token`.
///
/// Apps launched from the Finder get a minimal `PATH`, so this also looks in
/// the Homebrew folders. The token is read fresh on every call and is never
/// written anywhere or logged.
nonisolated struct GHCLI: GitHubTokenProviding {
    static let fallbackDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]

    var environment: [String: String] = ProcessInfo.processInfo.environment
    var isExecutableFile: @Sendable (String) -> Bool = {
        FileManager.default.isExecutableFile(atPath: $0)
    }
    var runner: any ProcessRunning = SystemProcessRunner()
    /// How long to wait for `gh auth token`, which can hang on a keychain
    /// prompt or a stuck credential helper. On timeout, `gh` is stopped.
    var timeout: Duration = .seconds(10)

    /// The folders searched for `gh`, in order: `PATH`, then the fallbacks.
    var searchDirectories: [String] {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (path + Self.fallbackDirectories).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The first executable `gh` in `searchDirectories`, if any.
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
        } catch is TimeoutError {
            throw GitHubError.ghTimedOut
        } catch {
            throw GitHubError.ghNotInstalled
        }
        let token = String(decoding: result.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.exitCode == 0, !token.isEmpty else { throw GitHubError.notLoggedIn }
        return token
    }
}
