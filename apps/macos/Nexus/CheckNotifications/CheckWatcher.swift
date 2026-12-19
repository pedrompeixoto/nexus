import Foundation
import Observation
import os

/// Alerts when CI fails on an open pull request that the user opened or is
/// assigned to. Only failures after `baseline`, when the watcher was made,
/// alert, so a relaunch never replays old ones.
@Observable
final class CheckWatcher {
    static let interval: Duration = .seconds(60)

    private(set) var lastCheck: Date?
    private(set) var isChecking = false
    private(set) var lastError: GitHubError?

    @ObservationIgnored let baseline: Date
    @ObservationIgnored private let notifier: any AlertDelivering
    @ObservationIgnored private let loader: any PullRequestChecksLoading
    @ObservationIgnored private let activity: any PullRequestActivityLoading
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (Duration) async throws -> Void

    /// The commit whose failure is dealt with, by pull request, until its CI passes.
    @ObservationIgnored private var handled: [PullRequest.ID: String] = [:]
    /// On its own task, since the first alert waits for the user to answer the
    /// permission prompt. Each waits for the one before.
    @ObservationIgnored private(set) var delivery: Task<Void, Never>?

    private static let log = Logger(subsystem: "com.pmpp.Nexus", category: "CheckWatcher")

    init(
        notifier: any AlertDelivering,
        loader: any PullRequestChecksLoading = GitHubPullRequestChecks(),
        activity: any PullRequestActivityLoading = GitHubPullRequestActivity(),
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.notifier = notifier
        self.loader = loader
        self.activity = activity
        self.now = now
        self.sleep = sleep
        baseline = now()
    }

    func run() async {
        while !Task.isCancelled {
            await check()
            do {
                try await sleep(Self.interval)
            } catch {
                return
            }
        }
    }

    func check() async {
        // Two checks at once would both find the same failure, and alert twice.
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            try await poll()
            lastError = nil
        } catch let error where isCancellation(error) {
            return
        } catch {
            let failure = error as? GitHubError ?? .api(error.localizedDescription)
            lastError = failure
            Self.log.info("Check failed: \(String(describing: failure), privacy: .public)")
        }
        lastCheck = now()
    }

    private func poll() async throws {
        let checks = try await loader.checks()
        var handled = handled
        var failures: [FailedChecks] = []
        var failure: (any Error)?
        for check in checks {
            let id = check.pullRequest.id
            if check.state == .passing { handled[id] = nil }
            guard check.state == .failing, handled[id] != check.commit else { continue }
            do {
                let activity = try await activity.activity(of: check.pullRequest.number, in: check.pullRequest.repository)
                // After a push or a rerun in between, the next check looks again.
                guard activity.isOpen, activity.commit == check.commit, !activity.failedChecks.isEmpty else { continue }
                handled[id] = check.commit
                guard activity.failedChecks.contains(where: { $0.date.map { $0 > baseline } ?? false }) else { continue }
                failures.append(FailedChecks(pullRequest: check.pullRequest, commit: check.commit, names: activity.failedChecks.map(\.name)))
            } catch let error where isCancellation(error) {
                throw error
            } catch {
                // Not handled, so the next check tries this one again.
                failure = error
            }
        }
        self.handled = handled
        Self.log.debug("\(checks.count, privacy: .public) pull requests, \(failures.count, privacy: .public) with new failures")

        let alerts = CheckAlerts.alerts(for: failures)
        if !alerts.isEmpty {
            delivery = Task { [previous = delivery, notifier] in
                await previous?.value
                await notifier.deliver(alerts)
            }
        }
        if let failure { throw failure }
    }
}
