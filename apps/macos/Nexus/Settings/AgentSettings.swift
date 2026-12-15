import AppKit
import SwiftUI

struct AgentSettings: View {
    let connection: AgentConnection
    let agents: AgentsModel
    @Bindable var preferences: AgentPreferences

    @State private var showsPreview: Bool
    @Environment(\.revealSetting) private var revealSetting
    private static let previewID = "agents.preview"

    init(connection: AgentConnection, agents: AgentsModel, preferences: AgentPreferences, showsPreview: Bool = false) {
        self.connection = connection
        self.agents = agents
        self.preferences = preferences
        _showsPreview = State(initialValue: showsPreview)
    }

    var body: some View {
        SettingsSection(title: "Agents") {
            claudeCodeRow
            if showsPreview {
                // In a stack, because a section gives its rows IDs of its own,
                // which would hide this one from the page.
                VStack(spacing: 0) {
                    previewRow.id(Self.previewID)
                }
            }
            listenerRow
            SettingsTextRow(
                label: "Linear workspace",
                text: $preferences.linearWorkspaceInput,
                placeholder: "acme",
                help: "Links issue IDs in branch names, such as PER-102, to linear.app/\(preferences.linearWorkspace.isEmpty ? "workspace" : preferences.linearWorkspace).",
                error: preferences.isWorkspaceInputValid ? nil : "Use the workspace's URL key, such as acme in linear.app/acme."
            )
        }
        .onAppear { connection.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connection.refresh()
        }
        .onChange(of: connection.state) { _, state in
            if state == .connected { showsPreview = false }
        }
        .task(id: showsPreview) {
            guard showsPreview else { return }
            // The preview can be taller than what's left of the window, so wait for
            // the window to grow, then show the preview's buttons.
            try? await Task.sleep(for: .milliseconds(100))
            revealSetting(Self.previewID)
        }
    }

    @ViewBuilder private var claudeCodeRow: some View {
        SettingsRow(title: "Claude Code") {
            VStack(alignment: .leading, spacing: 0) {
                status
                if let error = connection.actionError, connection.state != .unreadable(error) {
                    SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: error)
                }
            }
        } control: {
            HStack(spacing: Spacing.sm) {
                if connection.canUndoDisconnect {
                    Button(action: connection.undoDisconnect) {
                        HStack(spacing: Spacing.xs) {
                            Text("Undo")
                            ShortcutHint("⌘Z")
                        }
                    }
                    .buttonStyle(.nexus(.secondary))
                    .keyboardShortcut("z", modifiers: .command)
                    .help("Add Nexus's hooks back (⌘Z)")
                }
                control
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch connection.state {
        case .checking:
            Text("Checking…")
        case .connected:
            SettingsStatus(tone: .success, systemImage: "checkmark.circle", text: "Connected. Claude Code sessions send their events to Nexus.")
        case .partlyConnected:
            SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "Some of Nexus's hooks are missing from \(connection.settingsPath).")
        case .notConnected:
            if connection.canUndoDisconnect {
                SettingsStatus(tone: .neutral, systemImage: "minus.circle", text: "Disconnected. Nexus's hooks are removed; nothing else changed.")
            } else {
                SettingsStatus(tone: .neutral, systemImage: "minus.circle", text: "Not connected. Connect to see your Claude Code sessions in Agents.")
            }
        case let .unreadable(message):
            SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: message)
        }
    }

    @ViewBuilder private var control: some View {
        switch connection.state {
        case .checking:
            EmptyView()
        case .connected:
            Button("Disconnect", action: connection.disconnect)
                .buttonStyle(.nexus(.destructive))
        case .partlyConnected, .notConnected:
            if !showsPreview {
                Button("Connect") { showsPreview = true }
                    .buttonStyle(.nexus(.primary))
            }
        case .unreadable:
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([connection.hooks.settingsURL])
            }
            .buttonStyle(.nexus(.secondary))
        }
    }

    private var previewRow: some View {
        let events = connection.eventsToAdd
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Adds this hook to \(connection.settingsPath)")
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("One entry for each of these \(events.count) events, after any hooks already there:")
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                Text(verbatim: events.joined(separator: ", "))
                    .textStyle(.code)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CodeBlock(text: connection.preview)
            Text("Nexus backs the file up to settings.json.nexus-backup first and changes nothing else. The hook sends each event to Nexus and exits at once when Nexus isn't running. Sessions already running may need a restart to pick it up.")
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.sm) {
                Spacer(minLength: 0)
                Button {
                    showsPreview = false
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text("Cancel")
                        ShortcutHint("esc")
                    }
                }
                .buttonStyle(.nexus(.secondary))
                .keyboardShortcut(.cancelAction)
                Button {
                    connection.connect()
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text("Add hooks")
                        ShortcutHint("⌘↵", onAccent: true)
                    }
                }
                .buttonStyle(.nexus(.primary))
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var listenerRow: some View {
        if let error = agents.listenerError {
            SettingsRow(title: "Agent events") {
                SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "Can't listen for events. \(error)")
            } control: {
                Button("Retry") { agents.startListening() }
                    .buttonStyle(.nexus(.primary))
            }
        } else {
            SettingsRow("Agent events", subtitle: "Nexus listens while it's open. Agents run as usual when it's closed.") {
                EmptyView()
            }
        }
    }
}
