import AppKit
import SwiftUI

struct SettingsView: View {
    let alertSettings: AlertSettings
    let notifier: Notifier
    let commentWatcher: CommentWatcher
    let dotfilesSettings: DotfilesSettings
    let agentConnection: AgentConnection
    let agents: AgentsModel
    let agentPreferences: AgentPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            NotificationSettings(alertSettings: alertSettings, notifier: notifier, commentWatcher: commentWatcher)
            DotfilesSettingsSection(settings: dotfilesSettings)
            AgentSettings(connection: agentConnection, agents: agents, preferences: agentPreferences)
        }
        .padding(Spacing.xxl)
        .frame(width: Size.settings)
        .background(Color.background)
    }
}

struct NotificationSettings: View {
    @Bindable var alertSettings: AlertSettings
    let notifier: Notifier
    let commentWatcher: CommentWatcher

    @State private var testSent = false

    var body: some View {
        SettingsSection(title: "Notifications") {
            SettingsRow("Alert style", subtitle: alertSettings.style.explanation) {
                Picker("Alert style", selection: $alertSettings.style) {
                    ForEach(AlertStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            permissionRow
            SettingsRow("Test notification", subtitle: "Sends a sample in the current alert style.") {
                Button {
                    sendTest()
                } label: {
                    Label(testSent ? "Sent" : "Send test", systemImage: testSent ? "checkmark" : "bell")
                }
                .buttonStyle(.nexus(.secondary))
            }
            gitHubRow
        }
        .task { await notifier.refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may be back from System Settings with a new choice.
            Task { await notifier.refreshPermission() }
        }
    }

    @ViewBuilder private var permissionRow: some View {
        switch notifier.permission {
        case .allowed:
            SettingsRow(title: "Banners") {
                SettingsStatus(tone: .success, systemImage: "checkmark.circle", text: "Allowed")
            } control: {
                EmptyView()
            }
        case .notDetermined:
            SettingsRow(title: "Banners") {
                SettingsStatus(tone: .neutral, systemImage: "questionmark.circle", text: "Not asked yet. Nexus asks the first time it alerts you.")
            } control: {
                Button("Allow banners") { Task { await notifier.requestPermission() } }
                    .buttonStyle(.nexus(.primary))
            }
        case .bannersOff:
            SettingsRow(title: "Banners") {
                SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "Off. Their style is None in System Settings.")
            } control: {
                openSystemSettingsButton
            }
        case .denied:
            SettingsRow(title: "Banners") {
                SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "Off. Turn them on in System Settings.")
            } control: {
                openSystemSettingsButton
            }
        case nil:
            SettingsRow("Banners", subtitle: "Checking…") { EmptyView() }
        }
    }

    private var openSystemSettingsButton: some View {
        Button("Open System Settings") { NSWorkspace.shared.open(Notifier.systemSettingsURL()) }
            .buttonStyle(.nexus(.primary))
    }

    private var gitHubRow: some View {
        SettingsRow(title: "GitHub") {
            if let error = commentWatcher.lastError {
                let presentation = GitHubErrorPresentation(error)
                SettingsStatus(tone: .warning, systemImage: presentation.systemImage, text: "Can't check for comments. \(presentation.title).")
                    .help(presentation.message)
            } else if let lastCheck = commentWatcher.lastCheck {
                TimelineView(.everyMinute) { _ in
                    Text("Checks for comments about once a minute. Last checked \(lastCheck, format: .relative(presentation: .named)).")
                }
            } else {
                Text("Checks for comments about once a minute.")
            }
        } control: {
            Button("Check now") { Task { await commentWatcher.check() } }
                .buttonStyle(.nexus(.secondary))
                .disabled(commentWatcher.isChecking)
        }
    }

    private func sendTest() {
        let style = alertSettings.style
        Task {
            await notifier.deliver([Alert(
                id: "test-\(UUID().uuidString)",
                title: "Test notification",
                subtitle: "Alert style: \(style.title)",
                body: "New comments on your pull requests will look like this.",
                spokenText: "This is a test notification from Nexus.",
                url: CommentAlerts.summaryURL
            )])
        }
        testSent = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            testSent = false
        }
    }
}
