import Foundation

nonisolated enum GitHubError: Error, Equatable, Sendable {
    case ghNotInstalled
    /// Also used when GitHub rejects the token.
    case notLoggedIn
    case ghTimedOut
    case network(String)
    /// HTTP 502, 503 or 504. GitHub also answers a query that takes it longer
    /// than about 10 seconds this way, so a smaller query can work.
    case unavailable(status: Int)
    case api(String)

    var isNotConnected: Bool {
        switch self {
        case .ghNotInstalled, .notLoggedIn: true
        case .ghTimedOut, .network, .unavailable, .api: false
        }
    }
}

/// URLSession reports a cancelled task as `URLError(.cancelled)`, not as
/// `CancellationError`.
nonisolated func isCancellation(_ error: any Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}
