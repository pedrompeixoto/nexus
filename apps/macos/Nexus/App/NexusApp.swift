import SwiftUI

@main
struct NexusApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            if Self.isRunningTests {
                // Unit tests run inside the app; don't load anything from GitHub.
                EmptyView()
            } else {
                AppShell()
            }
        }
        .commands {
            SidebarCommands()
            AppCommands()
        }

        Settings {
            SettingsView(
                alertSettings: appDelegate.alertSettings,
                notifier: appDelegate.notifier,
                commentWatcher: appDelegate.commentWatcher
            )
        }
    }

    static var isRunningTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }
}
