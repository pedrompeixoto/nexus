import AppKit
import SwiftUI

struct AgentsView: View {
    let model: AgentsModel
    let telemetry: AgentTelemetry
    @Bindable var screen: AgentsScreen
    let connection: AgentConnection
    let preferences: AgentPreferences

    @Environment(\.openSettings) private var openSettings
    @FocusState private var listFocused: Bool
    @FocusState private var isSearching: Bool
    @State private var keys = ListKeys()
    @State private var copied: String?
    @State private var showsWaiting = false

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            content
        }
        .onAppear { connection.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connection.refresh()
        }
        .focusedSceneValue(\.copyLink, model.selectedSession.flatMap(copyAction))
        .paletteSource("agents", screen: .agents, actions: { paletteActions })
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.border)
            .frame(height: Size.border)
    }

    private var paletteActions: [PaletteEntry] {
        guard model.listenerError == nil else {
            return [.action("agents/retry", title: "Retry Listening for Agents", systemImage: "arrow.clockwise") { model.startListening() }]
        }
        var actions = AgentsPage.allCases.map { page in
            PaletteEntry.action("agents/page-\(page.shortcut)", title: "Show \(page.title)", systemImage: page.systemImage, shortcut: page.shortcut) {
                screen.page = page
            }
        }
        actions.append(.action("agents/search", title: "Search Events", systemImage: "magnifyingglass", shortcut: "/", perform: search))
        let hidesMCP = screen.page == .insights && screen.showsMCP
        actions.append(.action(
            "agents/mcp", title: hidesMCP ? "Hide MCP Servers" : "Show MCP Servers", systemImage: "server.rack", shortcut: AgentsScreen.mcpShortcut
        ) { screen.toggleMCP() })
        if telemetry.receiverError != nil {
            actions.append(.action("agents/retry-telemetry", title: "Retry Receiving Telemetry", systemImage: "arrow.clockwise", perform: receive))
        }
        guard let session = model.selectedSession else { return actions }
        let hasLink = session.issue.flatMap(preferences.issueURL) != nil
        actions.append(.action("agents/clear-selection", title: "Show All Sessions", systemImage: "xmark", shortcut: "esc") { model.selection = nil })
        return actions + AgentPalette.sessionActions(
            session,
            openIssue: hasLink ? { openIssue(session) } : nil,
            copyLink: hasLink ? { copyAction(session)?() } : nil,
            copy: { copy($0, done: "Copied") },
            openShortcut: "o"
        )
    }

    // MARK: - Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            header(showsActivity: true)
            header(showsActivity: false)
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    private func header(showsActivity: Bool) -> some View {
        HStack(spacing: Spacing.lg) {
            Text("Agents")
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let copied {
                Text(copied)
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            if telemetry.totals.events > 0 {
                HeaderFigure(title: "Spend", value: AgentFormat.cost(telemetry.totals.cost))
                HeaderFigure(title: "Tokens", value: AgentFormat.tokens(telemetry.totals.tokens))
                if showsActivity { ActivityChart(telemetry: telemetry) }
                if telemetry.totals.modelErrors > 0 { errorsButton }
            }
            waitingButton
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var errorsButton: some View {
        let count = telemetry.totals.modelErrors
        return Button {
            screen.search = ""
            screen.hiddenGroups = Set(TelemetryGroup.allCases).subtracting([.alerts])
            screen.page = .events
        } label: {
            Text("\(count) \(count == 1 ? "error" : "errors")")
                .foregroundStyle(Color.error)
        }
        .buttonStyle(.nexus(.secondary, compact: true))
        .fixedSize()
        .help("Model calls that failed. Show them in Raw events")
    }

    private var waitingButton: some View {
        let waiting = model.waiting
        return Button { showsWaiting.toggle() } label: {
            Label(waiting.isEmpty ? "Nothing needs you" : "\(waiting.count) need\(waiting.count == 1 ? "s" : "") you", systemImage: "hand.raised")
                .foregroundStyle(waiting.isEmpty ? Color.textPrimary : Color.warning)
        }
        .buttonStyle(.nexus(.secondary))
        .disabled(waiting.isEmpty)
        .fixedSize()
        .popover(isPresented: $showsWaiting, arrowEdge: .bottom) {
            WaitingList(agents: waiting, name: name) { agent in
                showsWaiting = false
                openTranscript(agent.id)
            }
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if let error = model.listenerError {
            StateMessage(
                systemImage: "exclamationmark.triangle",
                title: "Nexus can't listen for agents",
                message: error
            ) {
                EmptyView()
            } actions: {
                Button("Retry") { model.startListening() }
                    .buttonStyle(.nexus(.primary))
            }
        } else if model.sessions.isEmpty, telemetry.events.isEmpty {
            noSessions
        } else {
            VStack(spacing: 0) {
                // Outside the focusable list, so its button doesn't draw the list's focus ring.
                if let problem {
                    notice(problem)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.vertical, Spacing.sm)
                    divider
                }
                HStack(spacing: 0) {
                    cards
                        .frame(width: Size.agents)
                    Rectangle()
                        .fill(Color.border)
                        .frame(width: Size.border)
                    pages
                }
            }
        }
    }

    @ViewBuilder private var noSessions: some View {
        if connection.isConnected || connection.state == .checking {
            StateMessage(
                systemImage: "terminal",
                title: "No agents running",
                message: "Start a Claude Code session and it shows up here within a few seconds."
            ) {
                EmptyView()
            } actions: {
                settingsButton(.secondary)
            }
        } else {
            StateMessage(
                systemImage: "powerplug",
                title: "Connect Claude Code",
                message: "Nexus shows your agents once Claude Code sends it events. Connect it in Settings, which shows what it adds first."
            ) {
                EmptyView()
            } actions: {
                settingsButton(.primary)
            }
        }
    }

    private enum Problem {
        case notConnected, partlyConnected, receiver(String)
    }

    private var problem: Problem? {
        switch connection.state {
        case .notConnected, .unreadable: .notConnected
        case .partlyConnected: .partlyConnected
        case .connected, .checking: telemetry.receiverError.map(Problem.receiver)
        }
    }

    private func notice(_ problem: Problem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            switch problem {
            case .notConnected:
                Text("Claude Code isn't connected, so new sessions won't show up.")
                Button("Open Settings") { openSettings() }
            case .partlyConnected:
                Text("Claude Code doesn't send Nexus its tokens, cost and messages yet.")
                Button("Update in Settings") { openSettings() }
            case let .receiver(message):
                Text("Nexus can't receive tokens, cost and messages. \(message)")
                Button("Retry", action: receive)
            }
        }
        .buttonStyle(.nexus(.plain, compact: true))
        .foregroundStyle(Color.textSecondary)
        .textStyle(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private var cards: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    let cards = model.cards
                    HStack {
                        Text("Sessions")
                            .textStyle(.caption, weight: .semibold)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: Spacing.sm)
                        Text("\(cards.count { $0.mood == .working || $0.mood == .needsMe }) of \(cards.count) active")
                            .textStyle(.caption)
                    }
                    .foregroundStyle(Color.textSecondary)
                    if cards.isEmpty {
                        Text("No agents are running.")
                            .textStyle(.body)
                            .foregroundStyle(Color.textSecondary)
                    }
                    ForEach(cards) { card in
                        AgentCardView(
                            card: card,
                            telemetry: telemetry.sessions[card.id],
                            issueURL: card.session.issue.flatMap(preferences.issueURL),
                            selection: model.selection,
                            showsFocus: listFocused,
                            select: { id in
                                model.selection = id
                                listFocused = true
                            },
                            open: openTranscript,
                            openIssue: { openIssue(card.session) }
                        )
                    }
                }
                .padding(Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down, action: handleKey)
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onAppear { listFocused = true }
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                pagePicker.pickerStyle(.segmented)
                pagePicker.pickerStyle(.menu)
            }
            .padding(Spacing.md)
            if let session = model.selectedSession {
                HStack(spacing: Spacing.sm) {
                    Text("Showing \(name(session.id) ?? session.displayName)")
                        .textStyle(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        model.selection = nil
                        listFocused = true
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text("Show all")
                            ShortcutHint("esc")
                        }
                    }
                    .buttonStyle(.nexus(.plain, compact: true))
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.sm)
            }
            divider
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .trailing) { inspector }
        }
        .frame(maxWidth: .infinity)
    }

    private var pagePicker: some View {
        Picker("Page", selection: $screen.page) {
            ForEach(AgentsPage.allCases) { page in
                Text(page.title).tag(page).help("\(page.title) (\(page.shortcut))")
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder private var inspector: some View {
        if let event = screen.inspected {
            EventInspector(event: event) { closeInspector() }
                .frame(maxWidth: Size.agents)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.border)
                        .frame(width: Size.border)
                }
                .onExitCommand { closeInspector() }
        }
    }

    @ViewBuilder private var page: some View {
        let filter = AgentFilter(model.selectedSession)
        switch screen.page {
        case .room:
            if model.cards.isEmpty {
                noPage("Nobody's here yet", "Each running session gets a desk.", systemImage: "cat")
            } else {
                AgentRoomView(cards: model.cards, selection: model.selection) { openTranscript($0.id) }
                    .padding(Spacing.md)
            }
        case .transcript:
            transcript
        case .events:
            AgentEventsView(
                events: telemetry.events.filter(filter.includes), showsSession: filter == .all, screen: screen, name: name, isSearching: $isSearching,
                leaveSearch: { listFocused = true }
            )
        case .insights:
            if telemetry.events.isEmpty {
                noPage("No usage yet", "Cost, tokens and tools add up here while an agent works.", systemImage: "chart.bar")
            } else {
                AgentInsightsView(
                    insights: AgentInsights(telemetry.events.lazy.filter(filter.includes), name: agentName), showsMCP: $screen.showsMCP
                ) { screen.inspected = $0 }
            }
        }
    }

    @ViewBuilder private var transcript: some View {
        let selected = model.selectedSession
        let newest = telemetry.sessions.filter { model.sessions[$0.key] != nil && !$0.value.turns.isEmpty }
            .max { $0.value.lastEvent < $1.value.lastEvent }?.key
        if let key = selected.map({ $0.parentID ?? $0.id }) ?? newest, let session = model.sessions[key],
           let usage = telemetry.sessions[key], !usage.turns.isEmpty {
            AgentTranscriptView(
                session: session, subagent: selected?.isSubagent == true ? selected : nil, telemetry: usage,
                isFollowing: selected == nil
            ) { screen.inspected = $0 }
        } else {
            noPage("No messages yet", "Prompts and replies show up here from a session's next prompt.", systemImage: "text.bubble")
        }
    }

    private func noPage(_ title: String, _ message: String, systemImage: String) -> some View {
        StateMessage(systemImage: systemImage, title: title, message: message) {
            EmptyView()
        } actions: {
            if !connection.isConnected, connection.state != .checking { settingsButton(.secondary) }
        }
    }

    // MARK: - Actions

    /// A session's name, or its session's and its own for a subagent.
    private func name(_ key: String) -> String? {
        guard let session = model.sessions[key] else { return nil }
        guard let parent = session.parentID.flatMap({ model.sessions[$0] }) else { return session.displayName }
        return "\(parent.displayName) › \(session.displayName)"
    }

    private func agentName(_ key: String) -> String? { model.sessions[key]?.displayName }

    private func openTranscript(_ key: String) {
        model.selection = key
        screen.page = .transcript
        listFocused = true
    }

    private func closeInspector() {
        screen.inspected = nil
        listFocused = true
    }

    private func receive() {
        Task { await telemetry.startReceiving() }
    }

    private func search() {
        screen.page = .events
        // The field is there from the next update on.
        Task { isSearching = true }
    }

    private func openIssue(_ session: AgentSession) {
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
        if press.key == .escape || press.characters == "h" {
            if screen.inspected != nil {
                screen.inspected = nil
            } else if model.selection != nil {
                model.selection = nil
            } else {
                return .ignored
            }
            return .handled
        }
        if let page = Int(press.characters).flatMap(AgentsPage.init(rawValue:)) {
            screen.page = page
            return .handled
        }
        if press.characters == "/" {
            search()
            return .handled
        }
        if press.characters == AgentsScreen.mcpShortcut {
            screen.toggleMCP()
            return .handled
        }
        if press.characters == "o", let session = model.selectedSession, session.issue != nil {
            openIssue(session)
            return .handled
        }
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
        case .open: model.selection.map(openTranscript)
        case .copy: model.selectedSession.flatMap(copyAction)?()
        }
    }
}

private struct HeaderFigure: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
            Text(value)
                .textStyle(.body, weight: .semibold)
                .foregroundStyle(Color.textPrimary)
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .help("\(title) since Nexus opened")
    }
}

/// Events per minute, the newest at the trailing edge.
private struct ActivityChart: View {
    let telemetry: AgentTelemetry

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let counts = telemetry.activity(at: timeline.date)
            let most = max(counts.max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: Size.border) {
                ForEach(Array(counts.enumerated()), id: \.offset) { _, count in
                    Rectangle()
                        .fill(count > 0 ? Color.accent : Color.border)
                        .frame(width: Size.focusRing, height: max(Size.border, Size.control * CGFloat(count) / CGFloat(most)))
                }
            }
            .frame(height: Size.control, alignment: .bottom)
        }
        .help("Events in each of the last \(AgentTelemetry.minutes) minutes")
        .accessibilityHidden(true)
    }
}

private struct WaitingList: View {
    let agents: [AgentSession]
    let name: (String) -> String?
    let open: (AgentSession) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Waiting for you")
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(agents) { agent in
                Button { open(agent) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Spacing.sm) {
                            Text(name(agent.id) ?? agent.displayName)
                                .textStyle(.body, weight: .semibold)
                                .foregroundStyle(Color.textPrimary)
                            Spacer(minLength: Spacing.sm)
                            Text(agent.updatedAt, format: .relative(presentation: .named))
                                .textStyle(.caption)
                                .foregroundStyle(Color.textSecondary)
                        }
                        Text(agent.activity ?? "Waiting for you")
                            .textStyle(.caption)
                            .foregroundStyle(Color.textSecondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("Answer in Claude Code.")
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
        }
        .padding(Spacing.lg)
        .frame(width: Size.agents + Spacing.xxl)
    }
}
