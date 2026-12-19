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
                AppShell(
                    navigation: appDelegate.navigation,
                    pullRequests: appDelegate.pullRequests,
                    reviews: appDelegate.reviews,
                    babysitters: appDelegate.babysitters,
                    dotfiles: appDelegate.dotfiles,
                    agents: appDelegate.agents,
                    agentConnection: appDelegate.agentConnection,
                    agentTelemetry: appDelegate.agentTelemetry,
                    agentPreferences: appDelegate.agentPreferences
                )
            }
        }
        .defaultSize(width: Size.window, height: Size.windowHeight)
        .commands {
            SidebarCommands()
            AppCommands()
        }

        Settings {
            SettingsView(
                alertSettings: appDelegate.alertSettings,
                notifier: appDelegate.notifier,
                commentWatcher: appDelegate.commentWatcher,
                checkWatcher: appDelegate.checkWatcher,
                dotfilesSettings: appDelegate.dotfilesSettings,
                agentConnection: appDelegate.agentConnection,
                agents: appDelegate.agents,
                agentPreferences: appDelegate.agentPreferences,
                terminals: appDelegate.terminals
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
