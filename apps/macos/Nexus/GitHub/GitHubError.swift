import Foundation

/// Why Nexus couldn't get data from GitHub.
nonisolated enum GitHubError: Error, Equatable, Sendable {
    /// The `gh` CLI isn't on `PATH`, in `/opt/homebrew/bin` or in `/usr/local/bin`.
    case ghNotInstalled
    /// `gh` has no login for github.com, or GitHub rejected its token.
    case notLoggedIn
    /// `gh auth token` didn't answer in time, for example because it's
    /// waiting on a keychain prompt.
    case ghTimedOut
    /// GitHub couldn't be reached: offline, DNS, timeout, TLS.
    case network(String)
    /// GitHub answered with an error, or with something Nexus can't read.
    case api(String)

    /// True for the two "no connected account" cases.
    var isNotConnected: Bool {
        switch self {
        case .ghNotInstalled, .notLoggedIn: true
        case .ghTimedOut, .network, .api: false
        }
    }
}
