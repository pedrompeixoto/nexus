import Foundation
import Observation
import os

/// Only activity after `baseline`, when the watcher was made, alerts, so a
/// relaunch never replays old comments.
@Observable
final class CommentWatcher {
    static let minimumInterval: Duration = .seconds(60)

    private(set) var lastCheck: Date?
    private(set) var isChecking = false
    private(set) var lastError: GitHubError?

    @ObservationIgnored let baseline: Date
    @ObservationIgnored private let tokenProvider: any GitHubTokenProviding
    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private let notifier: any AlertDelivering
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (Duration) async throws -> Void

    @ObservationIgnored private var validators: CacheValidators?
    @ObservationIgnored private var interval = minimumInterval
    @ObservationIgnored private var checkedUntil: [String: Date] = [:]
    @ObservationIgnored private var notified: Set<String> = []
    @ObservationIgnored private var login: String?
    /// The first alert waits for the user to answer the permission prompt,
    /// so alerts go out on their own task instead of holding up the next
    /// check. Each waits for the one before, to keep their order and ask for
    /// permission once.
    @ObservationIgnored private(set) var delivery: Task<Void, Never>?

    private static let log = Logger(subsystem: "com.pmpp.Nexus", category: "CommentWatcher")

    init(
        notifier: any AlertDelivering,
        tokenProvider: any GitHubTokenProviding = GHCLI(),
        client: GitHubClient = GitHubClient(),
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.notifier = notifier
        self.tokenProvider = tokenProvider
        self.client = client
        self.now = now
        self.sleep = sleep
        baseline = now()
    }

    func run() async {
        while !Task.isCancelled {
            let delay = await check()
            do {
                try await sleep(delay)
            } catch {
                return
            }
        }
    }

    @discardableResult
    func check() async -> Duration {
        // Two checks at once would both see the same new comments before
        // either records them, and alert twice.
        guard !isChecking else { return interval }
        isChecking = true
        defer { isChecking = false }
        do {
            try await poll()
            lastError = nil
        } catch let error where isCancellation(error) {
            return interval
        } catch {
            let failure = error as? GitHubError ?? .api(error.localizedDescription)
            if failure == .notLoggedIn { login = nil }
            lastError = failure
            Self.log.info("Check failed: \(String(describing: failure), privacy: .public)")
        }
        lastCheck = now()
        return interval
    }

    static func interval(fromPollInterval seconds: Int?) -> Duration {
        max(minimumInterval, .seconds(seconds ?? 0))
    }

    var notificationsURL: URL {
        var components = URLComponents(url: GitHubClient.restBase.appending(path: "notifications"), resolvingAgainstBaseURL: false)!
        // A fixed URL, so GitHub's validators apply from one check to the next.
        components.queryItems = [
            URLQueryItem(name: "participating", value: "true"),
            URLQueryItem(name: "since", value: Self.timestamp(baseline)),
            URLQueryItem(name: "per_page", value: "50"),
        ]
        return components.url!
    }

    private func poll() async throws {
        let token = try await tokenProvider.token()
        let response = try await client.get(notificationsURL, token: token, validators: validators)
        interval = Self.interval(fromPollInterval: response.pollInterval)
        guard let body = response.body else {
            Self.log.debug("Not modified; next check in \(self.interval, privacy: .public)")
            return
        }

        let threads: [NotificationThread] = try GitHubClient.decodeREST(body)
        let changed = threads.compactMap { thread -> (NotificationThread, CommentedPullRequest, Date)? in
            guard let pullRequest = thread.pullRequest else { return nil }
            let since = checkedUntil[thread.id] ?? baseline
            return thread.updatedAt > since ? (thread, pullRequest, since) : nil
        }
        guard !changed.isEmpty else {
            Self.log.debug("\(threads.count, privacy: .public) threads, none changed; next check in \(self.interval, privacy: .public)")
            validators = response.validators
            return
        }

        let me = try await signedInLogin(token: token)
        var fresh: [PullRequestComment] = []
        var failure: (any Error)?
        for (thread, pullRequest, since) in changed {
            do {
                let comments = try await comments(on: pullRequest, since: since, token: token)
                fresh += comments.filter { isNew($0, me: me) && !fresh.contains($0) }
                checkedUntil[thread.id] = thread.updatedAt
            } catch let error where isCancellation(error) {
                throw error
            } catch {
                failure = error
            }
        }

        Self.log.debug("\(threads.count, privacy: .public) threads, \(changed.count, privacy: .public) changed, \(fresh.count, privacy: .public) new comments; next check in \(self.interval, privacy: .public)")
        notified.formUnion(fresh.map(\.id))
        let alerts = CommentAlerts.alerts(for: fresh, me: me)
        if !alerts.isEmpty {
            delivery = Task { [previous = delivery, notifier] in
                await previous?.value
                await notifier.deliver(alerts)
            }
        }

        if let failure {
            // Keep the old validators so the next check sees the threads
            // that failed again; the ones that worked won't alert twice.
            throw failure
        }
        validators = response.validators
    }

    func isNew(_ comment: PullRequestComment, me: String) -> Bool {
        comment.author.caseInsensitiveCompare(me) != .orderedSame
            && comment.createdAt > baseline
            && !notified.contains(comment.id)
    }

    private func signedInLogin(token: String) async throws -> String {
        if let login { return login }
        let user: GitHubUser = try await client.get(GitHubClient.restBase.appending(path: "user"), token: token)
        login = user.login
        return user.login
    }

    private func comments(on pullRequest: CommentedPullRequest, since: Date, token: String) async throws -> [PullRequestComment] {
        let repo = GitHubClient.restBase.appending(path: "repos/\(pullRequest.repository)")
        let sinceItems = [URLQueryItem(name: "since", value: Self.timestamp(since)), URLQueryItem(name: "per_page", value: "100")]
        let issueCommentsURL = repo.appending(path: "issues/\(pullRequest.number)/comments").appending(queryItems: sinceItems)
        let reviewCommentsURL = repo.appending(path: "pulls/\(pullRequest.number)/comments").appending(queryItems: sinceItems)
        // Reviews can't be filtered by date, but they come oldest first.
        let reviewsURL = repo.appending(path: "pulls/\(pullRequest.number)/reviews").appending(queryItems: [URLQueryItem(name: "per_page", value: "100")])

        let client = client
        async let issueComments: [IssueCommentPayload] = client.get(issueCommentsURL, token: token)
        async let reviewComments: [ReviewCommentPayload] = client.get(reviewCommentsURL, token: token)
        async let reviews: [ReviewPayload] = client.get(reviewsURL, token: token)
        let (i, c, r) = try await (issueComments, reviewComments, reviews)
        return i.compactMap { PullRequestComment($0, on: pullRequest) }
            + c.compactMap { PullRequestComment($0, on: pullRequest) }
            + r.compactMap { PullRequestComment($0, on: pullRequest) }
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
