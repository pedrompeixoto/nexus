import AppKit
import UserNotifications

/// Owns the background services, so they run whether or not a window is open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let alertSettings: AlertSettings
    let notifier: Notifier
    let commentWatcher: CommentWatcher
    let dotfilesSettings: DotfilesSettings
    let dotfiles: DotfilesModel
    private var watching: Task<Void, Never>?

    override init() {
        alertSettings = AlertSettings()
        notifier = Notifier(settings: alertSettings)
        commentWatcher = CommentWatcher(notifier: notifier)
        dotfilesSettings = DotfilesSettings()
        dotfiles = DotfilesModel(settings: dotfilesSettings)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !NexusApp.isRunningTests else { return }
        UNUserNotificationCenter.current().delegate = self
        watching = Task { await commentWatcher.run() }
        Task { await notifier.refreshPermission() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        watching?.cancel()
        // Otherwise a running setup script outlives Nexus.
        dotfiles.cancel()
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
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
}
