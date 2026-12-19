import AppKit
import UserNotifications

/// Owns the background services, so they run whether or not a window is open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let alertSettings: AlertSettings
    let notifier: Notifier
    let commentWatcher: CommentWatcher
    let checkWatcher: CheckWatcher
    let dotfilesSettings: DotfilesSettings
    let dotfiles: DotfilesModel
    let navigation = AppNavigation()
    /// Here, so the list loads at launch, before its view opens.
    let pullRequests = PullRequestsModel(cache: PullRequestCache(), store: UserDefaults.standard)
    /// Here, so reviews and babysitters go on without a window.
    let reviews: ReviewsModel
    let babysitters: BabysitterModel
    let agents: AgentsModel
    let agentConnection = AgentConnection()
    let agentTelemetry = AgentTelemetry()
    let agentPreferences = AgentPreferences()
    let terminals = TerminalSettings()
    private var watching: Task<Void, Never>?
    private var watchingChecks: Task<Void, Never>?
    private var trackingAgents: Task<Void, Never>?
    private var babysitting: Task<Void, Never>?
    private var reviewing: Task<Void, Never>?

    override init() {
        alertSettings = AlertSettings()
        notifier = Notifier(settings: alertSettings)
        commentWatcher = CommentWatcher(notifier: notifier)
        checkWatcher = CheckWatcher(notifier: notifier)
        dotfilesSettings = DotfilesSettings()
        dotfiles = DotfilesModel(settings: dotfilesSettings)
        agents = AgentsModel(alerts: notifier)
        let clones = CloneFolders()
        reviews = ReviewsModel(
            root: NexusApp.isRunningTests ? nil : ReviewsModel.defaultRoot, clones: clones, terminals: terminals, alerts: notifier,
            sessionStatus: { [agents] in agents.sessions[AgentSession.key(.claudeCode, $0)]?.status }
        )
        babysitters = BabysitterModel(
            root: NexusApp.isRunningTests ? nil : BabysitterModel.defaultRoot, clones: clones, terminals: terminals,
            sessionStatus: { [agents] in agents.sessions[AgentSession.key(.claudeCode, $0)]?.status }
        )
        super.init()
        agents.onEvent = { [agentTelemetry] in agentTelemetry.receive($0) }
        // A babysitter ends a turn after every event and goes on watching, and
        // a review has an alert of its own once its replies are drafted.
        agents.alertsWhenFinished = { [weak babysitters, weak reviews] in
            babysitters?.owns(sessionID: $0.sessionID) != true && reviews?.isReviewing(sessionID: $0.sessionID) != true
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !NexusApp.isRunningTests else { return }
        UNUserNotificationCenter.current().delegate = self
        watching = Task { await commentWatcher.run() }
        watchingChecks = Task { await checkWatcher.run() }
        Task { await pullRequests.refresh() }
        Task { await notifier.refreshPermission() }
        agentConnection.installer.refreshIfInstalled()
        agents.startListening()
        Task { await agentTelemetry.startReceiving() }
        trackingAgents = Task { await agents.run() }
        babysitting = Task { await babysitters.run() }
        reviewing = Task { await reviews.run() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !NexusApp.isRunningTests else { return }
        // `gh auth switch` runs in another app.
        Task { await pullRequests.refreshIfAccountChanged() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        watching?.cancel()
        watchingChecks?.cancel()
        trackingAgents?.cancel()
        babysitting?.cancel()
        reviewing?.cancel()
        agents.stopListening()
        agentTelemetry.stopReceiving()
        // Otherwise a running setup script outlives Nexus.
        dotfiles.cancel()
        reviews.stopForQuit()
    }

    func showAgent(_ key: String) {
        navigation.selection = .agents
        agents.selection = key
        showWindow()
    }

    func showPullRequest(_ id: PullRequest.ID) {
        navigation.selection = .pullRequests
        // It may have left the list, such as when it's merged.
        if pullRequests.rows.contains(where: { $0.id == id }) { pullRequests.selection = id }
        navigation.draftReplies = reviews[id]?.status == .ready ? id : nil
        showWindow()
    }

    private func showWindow() {
        NSApp.activate()
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            // Opening the running app again makes SwiftUI reopen its main window.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Without this, macOS hides banners while Nexus is the active app.
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let link = response.notification.request.content.userInfo[Alert.urlKey] as? String,
              let url = URL(string: link)
        else { return }
        await MainActor.run {
            if let key = AgentsModel.sessionKey(fromAlertURL: url) {
                showAgent(key)
            } else if let id = ReviewAlerts.pullRequest(fromAlertURL: url) {
                showPullRequest(id)
            } else {
                _ = NSWorkspace.shared.open(url)
            }
        }
    }
}
