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
    /// Whether `lastError` is only about some of the pull requests.
    private(set) var isPartial = false

    @ObservationIgnored let baseline: Date
    @ObservationIgnored private let notifier: any AlertDelivering
    @ObservationIgnored private let loader: any PullRequestChecksLoading
    @ObservationIgnored private let activity: any PullRequestActivityLoading
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (Duration) async throws -> Void

    private struct OldFailures: Equatable {
        let commit: String
        let count: Int
    }

    /// The commit that alerted, by pull request, until its CI passes.
    @ObservationIgnored private var alerted: [PullRequest.ID: String] = [:]
    /// Failures from before `baseline`, which aren't looked up again until
    /// their number changes. A rerun changes it too, while it runs.
    @ObservationIgnored private var old: [PullRequest.ID: OldFailures] = [:]
    /// On its own task, since the first alert waits for the user to answer the
    /// permission prompt. Each waits for the one before.
    @ObservationIgnored private(set) var delivery: Task<Void, Never>?

    private static let log = Logger(subsystem: "com.pmpp.Nexus", category: "CheckWatcher")

    init(
        notifier: any AlertDelivering,
        loader: any PullRequestChecksLoading = GitHubPullRequestChecks(),
        activity: any PullRequestActivityLoading = GitHubPullRequestActivity(includesComments: false),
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
            lastError = try await poll()
            isPartial = lastError != nil
        } catch let error where isCancellation(error) {
            return
        } catch {
            let failure = error as? GitHubError ?? .api(error.localizedDescription)
            lastError = failure
            isPartial = false
        }
        if let lastError {
            Self.log.info("Check failed: \(String(describing: lastError), privacy: .public)")
        }
        lastCheck = now()
    }

    /// Returns why it couldn't check some of the pull requests.
    private func poll() async throws -> GitHubError? {
        let result = try await loader.checks()
        var problem = result.problem
        var alerted = alerted
        var old = old
        var failures: [FailedChecks] = []
        for check in result.checks {
            let id = check.pullRequest.id
            guard case let .failing(count) = check.state else {
                if check.state == .passing { alerted[id] = nil }
                old[id] = nil
                continue
            }
            let current = OldFailures(commit: check.commit, count: count)
            guard alerted[id] != check.commit, old[id] != current else { continue }
            do {
                let activity = try await activity.activity(of: check.pullRequest.number, in: check.pullRequest.repository)
                // After a push or a rerun in between, the next check looks again.
                guard activity.isOpen, activity.commit == check.commit, !activity.failedChecks.isEmpty else { continue }
                guard activity.failedChecks.contains(where: { $0.date.map { $0 > baseline } ?? false }) else {
                    old[id] = current
                    continue
                }
                alerted[id] = check.commit
                old[id] = nil
                failures.append(FailedChecks(pullRequest: check.pullRequest, commit: check.commit, names: activity.failedChecks.map(\.name)))
            } catch let error where isCancellation(error) {
                throw error
            } catch {
                // The next check tries this one again.
                problem = error as? GitHubError ?? .api(error.localizedDescription)
            }
        }
        self.alerted = alerted
        self.old = old
        Self.log.debug("\(result.checks.count, privacy: .public) pull requests, \(failures.count, privacy: .public) with new failures")

        let alerts = CheckAlerts.alerts(for: failures)
        if !alerts.isEmpty {
            delivery = Task { [previous = delivery, notifier] in
                await previous?.value
                await notifier.deliver(alerts)
            }
        }
        return problem
    }
}
