import AppKit
import SwiftUI

struct AgentsView: View {
    let model: AgentsModel
    let connection: AgentConnection
    let preferences: AgentPreferences

    @Environment(\.openSettings) private var openSettings
    @FocusState private var listFocused: Bool
    @State private var keys = ListKeys()
    @State private var copied: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Color.border)
                .frame(height: Size.border)
            content
        }
        .onAppear { connection.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connection.refresh()
        }
        .focusedSceneValue(\.copyLink, model.selectedSession.flatMap(copyAction))
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            Text("Agents")
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.md)
            Group {
                if let copied {
                    Text(copied)
                } else if !model.sessions.isEmpty {
                    Text(summary)
                }
            }
            .textStyle(.caption)
            .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    private var summary: String {
        let active = model.sessions.values.filter { $0.status != .ended }
        let needsMe = active.count(where: { $0.status == .needsMe })
        let working = active.count(where: { $0.status == .working })
        let parts = [
            needsMe > 0 ? "\(needsMe) need\(needsMe == 1 ? "s" : "") you" : nil,
            working > 0 ? "\(working) working" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? "Nothing needs you" : parts.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        if let error = model.listenerError {
            AgentsStateMessage(
                systemImage: "exclamationmark.triangle",
                title: "Nexus can't listen for agents",
                message: error
            ) {
                Button("Retry") { model.startListening() }
                    .buttonStyle(.nexus(.primary))
            }
        } else if model.sessions.isEmpty {
            if connection.isConnected || connection.state == .checking {
                AgentsStateMessage(
                    systemImage: "terminal",
                    title: "No agents running",
                    message: "Start a Claude Code session and it shows up here within a few seconds."
                ) {
                    settingsButton(.secondary)
                }
            } else {
                AgentsStateMessage(
                    systemImage: "powerplug",
                    title: "Connect Claude Code",
                    message: "Nexus lists your agents once Claude Code sends it events. Connect it in Settings, which shows the hooks before adding them."
                ) {
                    settingsButton(.primary)
                }
            }
        } else {
            VStack(spacing: 0) {
                // Outside the focusable list, so its button doesn't draw the list's focus ring.
                if !connection.isConnected, connection.state != .checking {
                    notConnectedNotice
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.top, Spacing.lg)
                }
                list
            }
        }
    }

    private func settingsButton(_ variant: NexusButtonStyle.Variant) -> some View {
        Button {
            openSettings()
        } label: {
            HStack(spacing: Spacing.xs) {
                Text("Open Settings")
                ShortcutHint("⌘,", onAccent: variant == .primary)
            }
        }
        .buttonStyle(.nexus(variant))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    section("Running", rows: model.activeRows, empty: "No agents are running.")
                    if !model.endedRows.isEmpty {
                        section("Ended", rows: model.endedRows, empty: "", caption: "Cleared an hour after they end.")
                    }
                }
                .padding(Spacing.xxl)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down, action: handleKey)
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onAppear {
                listFocused = true
                if model.selectedSession == nil { model.selectFirst() }
            }
        }
    }

    private var notConnectedNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            Text("Claude Code isn't connected, so new sessions won't show up.")
                .foregroundStyle(Color.textSecondary)
            Button("Open Settings") { openSettings() }
                .buttonStyle(.nexus(.plain, compact: true))
        }
        .textStyle(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, rows: [AgentRow], empty: String, caption: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text(title)
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                Badge(label: "\(rows.filter { !$0.isChild }.count)", monospaced: true)
                if let caption {
                    Text(caption)
                        .textStyle(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text(empty)
                        .textStyle(.body)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.border)
                                .frame(height: Size.border)
                                .padding(.leading, Spacing.md + Size.icon + Spacing.md + (row.isChild ? Size.icon + Spacing.md : 0))
                        }
                        AgentRowView(
                            row: row,
                            issueURL: row.session.issue.flatMap(preferences.issueURL),
                            isSelected: row.id == model.selection,
                            showsFocus: listFocused && row.id == model.selection,
                            select: {
                                model.selection = row.id
                                listFocused = true
                            },
                            open: { open(row.session) },
                            copy: { copyAction(row.session)?() }
                        )
                        .id(row.id)
                    }
                }
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
        }
    }

    private func open(_ session: AgentSession) {
        guard let issue = session.issue else { return }
        if let url = preferences.issueURL(issue) {
            NSWorkspace.shared.open(url)
        } else {
            openSettings()
        }
    }

    private func copyAction(_ session: AgentSession) -> ViewAction? {
        if let url = session.issue.flatMap(preferences.issueURL) {
            return ViewAction { copy(url.absoluteString, done: "Link copied") }
        }
        if let branch = session.branch {
            return ViewAction { copy(branch, done: "Branch copied") }
        }
        return nil
    }

    private func copy(_ text: String, done: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = done
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = nil
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        let key: ListKeys.Key = switch press.key {
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .returnKey
        default: .character(press.characters)
        }
        switch keys.handle(key) {
        case .unhandled:
            return .ignored
        case .pending:
            return .handled
        case let .command(command):
            perform(command)
            return .handled
        }
    }

    private func perform(_ command: ListCommand) {
        switch command {
        case .up: model.moveSelection(by: -1)
        case .down: model.moveSelection(by: 1)
        case .first: model.selectFirst()
        case .last: model.selectLast()
        case .open: model.selectedSession.map(open)
        case .copy: model.selectedSession.flatMap(copyAction)?()
        }
    }
}

private struct AgentsStateMessage<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .textStyle(.title)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            Text(title)
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textStyle(.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: Spacing.sm) {
                actions
            }
            .padding(.top, Spacing.sm)
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
