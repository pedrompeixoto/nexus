import Foundation

nonisolated enum GitHubError: Error, Equatable, Sendable {
    case ghNotInstalled
    /// Also used when GitHub rejects the token.
    case notLoggedIn
    case ghTimedOut
    case network(String)
    case api(String)

    var isNotConnected: Bool {
        switch self {
        case .ghNotInstalled, .notLoggedIn: true
        case .ghTimedOut, .network, .api: false
        }
    }
}
