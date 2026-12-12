import SwiftUI

@main
struct NexusApp: App {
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
    }

    private static var isRunningTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }
}
