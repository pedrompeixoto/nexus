import AppKit
import SwiftUI

struct AgentSettings: View {
    let connection: AgentConnection
    let agents: AgentsModel
    @Bindable var preferences: AgentPreferences
    @Bindable var terminals: TerminalSettings

    @State private var showsPreview: Bool
    @Environment(\.revealSetting) private var revealSetting
    private static let previewID = "agents.preview"

    init(connection: AgentConnection, agents: AgentsModel, preferences: AgentPreferences, terminals: TerminalSettings, showsPreview: Bool = false) {
        self.connection = connection
        self.agents = agents
        self.preferences = preferences
        self.terminals = terminals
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
            terminalRow
            SettingsTextRow(
                label: "Linear workspace",
                text: $preferences.linearWorkspaceInput,
                placeholder: "acme",
                help: "Links issue IDs in branch names, such as PER-102, to linear.app/\(preferences.linearWorkspace.isEmpty ? "workspace" : preferences.linearWorkspace).",
                error: preferences.isWorkspaceInputValid ? nil : "Use the workspace's URL key, such as acme in linear.app/acme."
            )
        }
        .onAppear {
            connection.refresh()
            terminals.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connection.refresh()
            terminals.refresh()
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
            if let key = connection.telemetryConflict {
                SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "No tokens, cost or messages: \(connection.settingsPath) already sends telemetry elsewhere (\(key)), so Nexus leaves it alone.")
            }
        case .partlyConnected:
            SettingsStatus(tone: .warning, systemImage: "exclamationmark.triangle", text: "Some of Nexus's settings are missing from \(connection.settingsPath), so Agents can't show everything.")
        case .notConnected:
            if connection.canUndoDisconnect {
                SettingsStatus(tone: .neutral, systemImage: "minus.circle", text: "Disconnected. Nexus's hooks and variables are removed; nothing else changed.")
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
                Button(connection.state == .partlyConnected ? "Update" : "Connect") { showsPreview = true }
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
            if !events.isEmpty { hookPreview(events) }
            if let variables = connection.telemetryPreview { telemetryPreview(variables, file: events.isEmpty ? connection.settingsPath : "the same file") }
            Text("Nexus backs the file up to settings.json.nexus-backup first and changes nothing else. Claude Code runs as usual when Nexus isn't open. Sessions already running need a restart to pick it up.")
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
                        Text("Add to settings")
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

    private func hookPreview(_ events: [String]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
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
        }
    }

    private func telemetryPreview(_ variables: String, file: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Adds these variables to \(file)")
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("They send tokens, cost, prompts, replies and tool details to Nexus on this Mac. Nexus keeps them in memory until it quits.")
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CodeBlock(text: variables)
        }
    }

    @ViewBuilder private var terminalRow: some View {
        if terminals.installed.count > 1 {
            SettingsRow("Terminal", subtitle: "Reviews and babysitters open in \(terminals.current.name). Babysitters that already run stay where they are.") {
                Picker("Terminal", selection: $terminals.current) {
                    ForEach(terminals.installed) { terminal in
                        Text(terminal.name).tag(terminal)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        } else {
            SettingsRow("Terminal", subtitle: "Reviews and babysitters open in Terminal. Install Ghostty or iTerm2 to choose it here.") {
                EmptyView()
            }
        }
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
