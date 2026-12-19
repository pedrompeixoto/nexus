import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// xcodebuild passes `TEST_RUNNER_NEXUS_RENDER_DIR` to the tests as
/// `NEXUS_RENDER_DIR`. The command is in apps/macos/README.md.
@MainActor
@Suite(.enabled(if: RenderOutput.directory != nil, "Set NEXUS_RENDER_DIR to render the views"))
struct RenderSnapshots {
    static let windowSize = CGSize(width: 1000, height: 700)
    static let scale: CGFloat = 2

    @Test func renderStates() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await renderAll(to: folder)
    }

    static func unconfiguredDotfiles() -> DotfilesModel {
        DotfilesModel(settings: DotfilesSettings(store: MemoryStore()), store: MemoryStore())
    }

    @Test func renderDotfiles() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for state in DotfilesRenderState.all {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let model = try await state.model()
                let shell = AgentFixtures.shell(selection: .dotfiles, dotfiles: model)
                let png = try await render(shell, appearance: appearance)
                model.cancel()
                try png.write(to: folder.appendingPathComponent("dotfiles-\(state.name)-\(mode).png"))
            }
        }
    }

    @Test func renderSettingsWithDotfiles() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, String, String, String)] = [
            ("empty", "", "~/dotfiles", "install.sh"),
            ("filled", "git@github.com:you/dotfiles.git", "~/dotfiles", "install.sh"),
            ("invalid", "dotfiles", "dotfiles", "../install.sh"),
        ]
        for (name, url, path, script) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let settings = AlertSettings(store: MemoryStore())
                let notifier = Notifier(settings: settings, center: FakeBannerCenter(.allowed), speaker: FakeSpeaker(), beep: {})
                await notifier.refreshPermission()
                let watcher = CommentWatcher(
                    notifier: notifier,
                    tokenProvider: CountingTokenProvider(),
                    client: GitHubClient(transport: FakeTransport(json: "[]"))
                )
                let checkWatcher = CheckWatcher(notifier: notifier, loader: FakeChecks(), activity: FakeActivity())
                let dotfiles = DotfilesSettings(store: MemoryStore(), home: DotfilesRenderState.home)
                dotfiles.repositoryURL = url
                dotfiles.folder = path
                dotfiles.setupScript = script
                let view = SettingsView(
                    alertSettings: settings, notifier: notifier, commentWatcher: watcher, checkWatcher: checkWatcher, dotfilesSettings: dotfiles,
                    agentConnection: try AgentFixtures.connection(.missing), agents: AgentFixtures.model(),
                    agentPreferences: AgentFixtures.preferences(), terminals: .fake(installed: TerminalApp.supported)
                ).ignoresSafeArea()
                let png = try await render(view, appearance: appearance, size: nil)
                try png.write(to: folder.appendingPathComponent("settings-dotfiles-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderSettings() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, NotificationPermission, GitHubError?)] = [
            ("allowed", .allowed, nil),
            ("denied", .denied, nil),
            ("not-asked", .notDetermined, nil),
            ("banners-off", .bannersOff, nil),
            ("github-error", .allowed, .notLoggedIn),
        ]
        for (name, permission, error) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let settings = AlertSettings(store: MemoryStore())
                let notifier = Notifier(settings: settings, center: FakeBannerCenter(permission), speaker: FakeSpeaker(), beep: {})
                await notifier.refreshPermission()
                let watcher = CommentWatcher(
                    notifier: notifier,
                    tokenProvider: CountingTokenProvider(failure: error),
                    client: GitHubClient(transport: FakeTransport(json: "[]"))
                )
                await watcher.check()
                let checkWatcher = CheckWatcher(notifier: notifier, loader: FakeChecks(error: error), activity: FakeActivity())
                await checkWatcher.check()
                // The render window has a full-size content view; a Settings window's title bar sits above its content.
                let view = SettingsView(
                    alertSettings: settings, notifier: notifier, commentWatcher: watcher, checkWatcher: checkWatcher,
                    dotfilesSettings: DotfilesSettings(store: MemoryStore()),
                    agentConnection: try AgentFixtures.connection(.connected), agents: AgentFixtures.model(),
                    agentPreferences: AgentFixtures.preferences(), terminals: .fake(installed: TerminalApp.supported)
                ).ignoresSafeArea()
                let png = try await render(view, appearance: appearance, size: nil)
                try png.write(to: folder.appendingPathComponent("settings-\(name)-\(mode).png"))
            }
        }
    }
}

extension RenderSnapshots {
    @Test func renderCommandPalette() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, (CommandPaletteModel) -> Void)] = [
            ("empty", { _ in }),
            ("typing", { $0.query = "ref" }),
            ("no-results", { $0.query = "kubernetes" }),
            ("item-actions", { model in
                model.query = "418"
                _ = model.handle(.tab)
            }),
        ]
        for (name, apply) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let pullRequests = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
                await pullRequests.refresh()
                pullRequests.selection = Fixtures.selectedID
                let recents = RecentItems(store: MemoryStore())
                recents.add("pull-request/i1")
                recents.add("pull-request/m2")
                let registry = PaletteRegistry(recents: recents)
                let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: pullRequests, palette: registry), appearance: appearance) { window in
                    let model = CommandPaletteModel(catalog: registry.catalog(currentScreen: .pullRequests, navigate: { _ in }))
                    apply(model)
                    let palette = NSHostingView(rootView: CommandPaletteView(
                        model: model,
                        width: CommandPaletteController.width(in: window),
                        maxResultsHeight: CommandPaletteController.maxResultsHeight(in: window),
                        onKey: { _ in },
                        onRun: { _ in }
                    ).fixedSize())
                    return palette
                }
                try png.write(to: folder.appendingPathComponent("palette-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderCommandPaletteOnDotfiles() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let dotfiles = try await DotfilesRenderState(name: "success").model()
            let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
            let shell = AgentFixtures.shell(selection: .dotfiles, dotfiles: dotfiles, palette: registry)
            let png = try await render(shell, appearance: appearance) { window in
                NSHostingView(rootView: CommandPaletteView(
                    model: CommandPaletteModel(catalog: registry.catalog(currentScreen: .dotfiles, navigate: { _ in })),
                    width: CommandPaletteController.width(in: window),
                    maxResultsHeight: CommandPaletteController.maxResultsHeight(in: window),
                    onKey: { _ in },
                    onRun: { _ in }
                ).fixedSize())
            }
            try png.write(to: folder.appendingPathComponent("palette-dotfiles-empty-\(mode).png"))
        }
    }

    @Test func renderAgents() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, AgentFixtures.Settings, Bool, String?)] = [
            ("not-connected", .missing, false, nil),
            ("empty", .connected, false, nil),
            ("sessions", .connected, true, nil),
            ("sessions-selected", .connected, true, "claude-code:orbit"),
            ("sessions-not-connected", .missing, true, nil),
        ]
        for (name, settingsFile, withSessions, selection) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let agents = AgentFixtures.model()
                if withSessions { await AgentFixtures.fill(agents) }
                agents.selection = selection
                let shell = AgentFixtures.shell(agents: agents, connection: try AgentFixtures.connection(settingsFile))
                let png = try await render(shell, appearance: appearance)
                try png.write(to: folder.appendingPathComponent("agents-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderAgentPages() async throws {
        guard let folder = RenderOutput.directory else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, AgentsPage, String?, CGFloat?)] = [
            ("room", .room, nil, nil), ("room-narrow", .room, nil, 760), ("transcript", .transcript, "claude-code:lead", nil),
            ("events", .events, nil, nil), ("events-narrow", .events, "claude-code:w1", 760), ("insights", .insights, nil, nil),
            ("insights-mcp", .insights, nil, nil),
        ]
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (name, page, selection, width) in states {
                let agents = AgentFixtures.model()
                await AgentFixtures.fill(agents)
                agents.selection = selection
                let telemetry = AgentTelemetry()
                AgentFixtures.fill(telemetry)
                let screen = AgentsScreen(page: page)
                screen.showsMCP = name == "insights-mcp"
                if name == "events-narrow" { screen.inspected = telemetry.events.last { $0.kind == .toolResult } }
                let shell = AgentFixtures.shell(agents: agents, telemetry: telemetry, screen: screen)
                let png = try await render(shell, appearance: appearance, size: CGSize(width: width ?? Size.window, height: Size.windowHeight))
                try png.write(to: folder.appendingPathComponent("agents-page-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderAgentSettings() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, AgentFixtures.Settings, Bool, Bool)] = [
            ("connected", .connected, false, false),
            ("disconnected", .missing, false, false),
            ("preview", .missing, true, false),
            ("undo", .connected, false, true),
            ("partly", .partly, true, false),
            ("malformed", .malformed, false, false),
        ]
        for (name, settingsFile, preview, disconnect) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let connection = try AgentFixtures.connection(settingsFile)
                if disconnect { connection.disconnect() }
                let preferences = AgentFixtures.preferences()
                if name == "malformed" { preferences.linearWorkspaceInput = "acme corp" }
                let terminals = TerminalSettings.fake(installed: name == "disconnected" ? [.terminal] : name == "connected" ? TerminalApp.supported : [.terminal, .ghostty])
                if name != "disconnected" { terminals.current = .ghostty }
                let view = VStack(alignment: .leading, spacing: Spacing.xl) {
                    AgentSettings(connection: connection, agents: AgentFixtures.model(), preferences: preferences, terminals: terminals, showsPreview: preview)
                }
                .padding(Spacing.xxl)
                .frame(width: Size.settings)
                .background(Color.background)
                .ignoresSafeArea()
                let png = try await render(view, appearance: appearance, size: nil)
                try png.write(to: folder.appendingPathComponent("settings-agents-\(name)-\(mode).png"))
            }
        }
    }
}

@MainActor
enum AgentFixtures {
    enum Settings {
        case missing, connected, partly, malformed
    }

    static let helper = URL(fileURLWithPath: "/Users/example/Library/Application Support/Nexus/nexus-hook")

    static func shell(
        selection: SidebarItem = .agents,
        pullRequests: PullRequestsModel = PullRequestsModel(loader: FakeLoader()),
        reviews: ReviewsModel = ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake()),
        babysitters: BabysitterModel = BabysitFixtures.model(),
        dotfiles: DotfilesModel = RenderSnapshots.unconfiguredDotfiles(),
        agents: AgentsModel = model(),
        telemetry: AgentTelemetry = AgentTelemetry(),
        screen: AgentsScreen = AgentsScreen(),
        connection: AgentConnection? = nil,
        palette: PaletteRegistry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
    ) -> AppShell {
        AppShell(
            navigation: AppNavigation(selection: selection),
            pullRequests: pullRequests,
            reviews: reviews,
            babysitters: babysitters,
            dotfiles: dotfiles,
            agents: agents,
            agentConnection: connection ?? (try! Self.connection(.connected)),
            agentTelemetry: telemetry,
            agentPreferences: preferences(),
            agentsScreen: screen,
            palette: palette
        )
    }

    static func model() -> AgentsModel {
        AgentsModel(alerts: AlertRecorder(), branches: FakeBranchReader([
            "/Users/example/Projects/orbit": "feature/per-102-show-prs",
            "/Users/example/Projects/orbit/.worktrees/PER-118": "feature/per-118-sync-settings",
            "/Users/example/Projects/atlas": "main",
            "/Users/example/dotfiles": "task/dot-7-zsh-prompt",
        ]), sessionList: nil)
    }

    static func preferences() -> AgentPreferences {
        let preferences = AgentPreferences(store: MemoryStore())
        preferences.linearWorkspaceInput = "acme"
        return preferences
    }

    static func connection(_ settings: Settings) throws -> AgentConnection {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hooks = ClaudeCodeHooks(settingsURL: folder.appendingPathComponent("settings.json"), helperURL: helper, telemetry: ClaudeCodeTelemetry())
        switch settings {
        case .missing:
            break
        case .connected:
            try hooks.connect()
        case .partly:
            try Data(#"{"hooks":{"Stop":[\#(hooks.entry.formatted())]}}"#.utf8).write(to: hooks.settingsURL)
        case .malformed:
            try Data("{\n  \"model\": \"opus\",\n}\n".utf8).write(to: hooks.settingsURL)
        }
        let connection = AgentConnection(hooks: hooks, installer: HookHelperInstaller(bundled: helper, installed: folder.appendingPathComponent("nexus-hook")))
        connection.refresh()
        return connection
    }

    static func fill(_ telemetry: AgentTelemetry) {
        let now = Date().timeIntervalSince(TelemetryFixtures.start)
        func event(_ name: String, _ session: String, agent: String? = nil, prompt: String, minutesAgo: Double, _ attributes: [String: TelemetryValue]) -> TelemetryEvent {
            TelemetryFixtures.event(name, session: session, agent: agent, prompt: prompt, after: now - minutesAgo * 60, attributes)
        }
        func call(_ session: String, agent: String? = nil, prompt: String, minutesAgo: Double, cached: Double, cost: Double, model: String = "claude-opus-5-5", skill: String = "") -> TelemetryEvent {
            event("api_request", session, agent: agent, prompt: prompt, minutesAgo: minutesAgo, [
                "skill.name": .text(skill),
                "model": .text(model), "input_tokens": .number(1200), "cache_read_tokens": .number(cached), "output_tokens": .number(840),
                "cost_usd": .number(cost), "context_window_size": .number(200_000), "duration_ms": .number(cached / 10),
            ])
        }
        func tool(_ session: String, _ tool: String, _ input: String, agent: String? = nil, prompt: String, minutesAgo: Double, seconds: Double, failed: Bool = false) -> TelemetryEvent {
            event("tool_result", session, agent: agent, prompt: prompt, minutesAgo: minutesAgo, [
                "tool_name": .text(tool), "tool_input": .text(input), "success": .text(failed ? "false" : "true"), "duration_ms": .number(seconds * 1000),
                "error": failed ? .text("Exit code 1") : .text(""),
            ])
        }
        func mcp(_ session: String, _ server: String, _ tool: String, prompt: String, minutesAgo: Double, seconds: Double) -> TelemetryEvent {
            event("tool_result", session, prompt: prompt, minutesAgo: minutesAgo, [
                "tool_name": .text("mcp_tool"), "tool_parameters": .text(#"{"mcp_server_name":"\#(server)","mcp_tool_name":"\#(tool)"}"#),
                "success": .text("true"), "duration_ms": .number(seconds * 1000),
            ])
        }
        let events = [
            mcp("lead", "linear-server", "list_issues", prompt: "a", minutesAgo: 89.75, seconds: 0.4),
            mcp("lead", "linear-server", "get_issue", prompt: "b", minutesAgo: 40.7, seconds: 0.3),
            mcp("lead", "linear-server", "get_issue", prompt: "b", minutesAgo: 40.65, seconds: 0.2),
            mcp("lead", "plugin_claude-platform_docs", "search_docs", prompt: "b", minutesAgo: 40.5, seconds: 1.1),
            event("user_prompt", "lead", prompt: "a", minutesAgo: 90, ["prompt": .text("What's left in the Todo column?")]),
            call("lead", prompt: "a", minutesAgo: 89.8, cached: 24_000, cost: 0.11),
            event("assistant_response", "lead", prompt: "a", minutesAgo: 89.7, ["response": .text("Three issues: PER-118, PER-120 and PER-119. PER-119 is blocked by PER-120.")]),
            event("user_prompt", "lead", prompt: "b", minutesAgo: 41, ["prompt": .text("Take PER-118 and PER-120. Use one subagent for each and show me the diffs before you open any PR.")]),
            call("lead", prompt: "b", minutesAgo: 40.8, cached: 61_000, cost: 0.42, skill: "dev-loop"),
            tool("lead", "Read", #"{"file_path":"/Users/example/Projects/orbit/DESIGN.md"}"#, prompt: "b", minutesAgo: 40.6, seconds: 0.02),
            call("lead", agent: "w1", prompt: "b", minutesAgo: 22, cached: 38_000, cost: 0.3, model: "claude-sonnet-5-5", skill: "dev-loop"),
            tool("lead", "Bash", #"{"command":"swift test --filter SettingsSyncTests"}"#, agent: "w1", prompt: "b", minutesAgo: 12, seconds: 48, failed: true),
            tool("lead", "Edit", #"{"file_path":"/Users/example/Projects/orbit/SettingsSync.swift"}"#, agent: "w1", prompt: "b", minutesAgo: 8, seconds: 0.1),
            tool("lead", "Bash", #"{"command":"swift test --filter SettingsSyncTests"}"#, agent: "w1", prompt: "b", minutesAgo: 4, seconds: 51),
            call("lead", agent: "w2", prompt: "b", minutesAgo: 3, cached: 12_000, cost: 0.04, model: "claude-haiku-5-5"),
            call("lead", prompt: "b", minutesAgo: 1.5, cached: 164_000, cost: 0.61),
            event("assistant_response", "lead", prompt: "b", minutesAgo: 1.4, ["response": .text("PER-118's tests pass now. PER-120's agent is waiting for you to allow a command.")]),
            event("user_prompt", "orbit", prompt: "c", minutesAgo: 25, ["prompt": .text("Fix the flaky sync test")]),
            call("orbit", prompt: "c", minutesAgo: 24, cached: 52_000, cost: 0.37),
            tool("orbit", "Grep", #"{"pattern":"SyncTests"}"#, prompt: "c", minutesAgo: 23, seconds: 0.3),
            event("api_error", "orbit", prompt: "c", minutesAgo: 14, ["model": .text("claude-opus-5-5"), "status_code": .text("529"), "error": .text("Overloaded")]),
            call("orbit", prompt: "c", minutesAgo: 2, cached: 88_000, cost: 0.33, skill: "code-review"),
            call("atlas", prompt: "d", minutesAgo: 9, cached: 20_000, cost: 0.12, skill: "create-pr"),
        ]
        telemetry.receive(events.sorted { $0.time < $1.time })
    }

    static func fill(_ model: AgentsModel) async {
        let now = Date()
        func send(_ kind: AgentEvent.Kind, _ id: String, parent: String? = nil, cwd: String? = nil, activity: String? = nil,
                  name: String? = nil, type: String? = nil, minutesAgo: Double) {
            model.receive(AgentEvent(
                source: .claudeCode, sessionID: id, parentID: parent, kind: kind, cwd: cwd, activity: activity,
                name: name, agentType: type, timestamp: now.addingTimeInterval(-minutesAgo * 60)
            ))
        }
        let orbit = "/Users/example/Projects/orbit"
        send(.started, "lead", cwd: orbit, name: "Work through the Todo column", type: "team-lead", minutesAgo: 95)
        send(.started, "w1", parent: "lead", cwd: orbit, type: "general-purpose", minutesAgo: 40)
        send(.toolStarted, "w1", parent: "lead", cwd: orbit + "/.worktrees/PER-118", activity: "Editing SettingsSync.swift", minutesAgo: 0.2)
        send(.started, "w2", parent: "lead", cwd: orbit, type: "Explore", minutesAgo: 12)
        send(.needsInput, "w2", parent: "lead", cwd: orbit, activity: "Asking to use Bash: rm -rf build/cache", minutesAgo: 1)
        send(.started, "w3", parent: "lead", cwd: orbit, type: "code-reviewer", minutesAgo: 30)
        send(.ended, "w3", parent: "lead", cwd: orbit, activity: "Reviewed the diff", minutesAgo: 20)
        send(.promptSubmitted, "orbit", cwd: orbit, activity: "Thinking", name: "Fix the flaky sync test", minutesAgo: 25)
        send(.toolStarted, "orbit", cwd: orbit, activity: "Running swift test --filter SyncTests", minutesAgo: 0.5)
        send(.started, "atlas", cwd: "/Users/example/Projects/atlas", name: "Explain the build graph", minutesAgo: 60)
        send(.turnEnded, "atlas", cwd: "/Users/example/Projects/atlas", minutesAgo: 8)
        send(.started, "dot", cwd: "/Users/example/dotfiles", minutesAgo: 70)
        send(.ended, "dot", cwd: "/Users/example/dotfiles", activity: "Editing .zshrc", minutesAgo: 35)
        send(.started, "scratch", cwd: "/Users/example/scratch", minutesAgo: 5)
        await model.settle()
    }
}

enum RenderOutput {
    nonisolated static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["NEXUS_RENDER_DIR"], !path.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: path).standardizedFileURL
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .standardizedFileURL
        guard !(folder.path + "/").hasPrefix(repo.path + "/") else { return nil }
        return folder
    }
}

extension RenderSnapshots {
    private func renderAll(to folder: URL) async throws {
        let offline = GitHubError.network("The Internet connection appears to be offline.")
        let states: [(String, (PullRequestsModel, FakeLoader) async -> Void)] = [
            ("loaded", { model, _ in await model.refresh() }),
            ("empty", { model, loader in
                loader.set(.mine, [])
                loader.set(.involved, [])
                await model.refresh()
            }),
            ("gh-missing", { await Self.failToken(.ghNotInstalled, $0, $1) }),
            ("logged-out", { await Self.failToken(.notLoggedIn, $0, $1) }),
            ("gh-timed-out", { await Self.failToken(.ghTimedOut, $0, $1) }),
            ("network-error", { await Self.failToken(offline, $0, $1) }),
            ("api-error", { await Self.failToken(.unavailable(status: 502), $0, $1) }),
            ("refresh-failed", { model, loader in
                await model.refresh()
                await Self.failToken(.network("The request timed out."), model, loader)
            }),
            ("partial-results", { model, loader in
                loader.setPartialErrors([
                    "Resource protected by organization SAML enforcement. You must grant your OAuth token access to this organization.",
                ])
                await model.refresh()
            }),
            ("involved-loading", { model, loader in
                loader.hold(.involved)
                Task { await model.refresh() }
                while model[.mine].list == nil { await Task.yield() }
            }),
            ("involved-failed", { model, loader in
                loader.fail(.involved, with: GitHubError.unavailable(status: 502))
                await model.refresh()
            }),
            ("page-loading", { model, loader in
                loader.set(.involved, Fixtures.manyInvolved)
                await model.refresh()
                loader.hold(.involved)
            }),
            ("page-failed", { model, loader in
                loader.set(.involved, Fixtures.manyInvolved)
                await model.refresh()
                loader.fail(.involved, with: offline)
                await model.loadPage(of: .involved)
            }),
            ("page-failed-logged-out", { model, loader in
                loader.set(.involved, Fixtures.manyInvolved)
                await model.refresh()
                loader.fail(.involved, with: GitHubError.notLoggedIn)
                await model.loadPage(of: .involved)
            }),
            ("statuses-loading", { model, loader in
                loader.holdStatuses()
                Task { await model.refresh() }
                while model[.involved].list == nil || model[.mine].list == nil { await Task.yield() }
            }),
            ("saved-offline", { model, loader in
                loader.fail(.mine, with: offline)
                loader.fail(.involved, with: offline)
                await model.refresh()
            }),
        ]
        let saved = ["saved-offline": Fixtures.saved]

        for (name, load) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let loader = FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses, pageSize: 5)
                let cache = FakePullRequestCache(saved[name].map { ["octocat": $0] } ?? [:])
                let model = PullRequestsModel(loader: loader, cache: cache)
                await load(model, loader)
                if model.hasLoaded, !model.isEmpty { model.selection = Fixtures.selectedID }
                let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: model), appearance: appearance)
                loader.release(.involved)
                loader.releaseStatuses()
                try png.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderFilteredPullRequests() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, [PullRequestFilters.Option])] = [
            ("some", [.checks(.failing), .checks(.pending), .draft(.ready)]),
            ("wide", [.checks(.failing), .checks(.pending), .checks(.passing), .review(.changesRequested), .review(.reviewRequired), .draft(.ready)]),
            ("no-match", [.checks(.none), .review(.changesRequested), .draft(.draft)]),
        ]
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, options) in states {
                let model = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
                await model.refresh()
                options.forEach(model.toggle)
                let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: model), appearance: appearance)
                try png.write(to: folder.appendingPathComponent("filters-\(name)-\(mode).png"))
            }
            var filters = PullRequestFilters()
            states[0].1.forEach { filters.toggle($0) }
            let menu = PullRequestFilterMenu(filters: filters, toggle: { _ in }, clear: {}, close: {})
                .padding(Spacing.xxl).background(Color.surface).ignoresSafeArea()
            let png = try await render(menu, appearance: appearance, size: nil)
            try png.write(to: folder.appendingPathComponent("filters-menu-\(mode).png"))
        }
    }

    @Test func renderSearchedPullRequests() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, String, [PullRequestFilters.Option], CGSize)] = [
            ("some", "acme", [.checks(.failing), .draft(.ready)], Self.windowSize),
            ("no-match", "session pelican", [], Self.windowSize),
            ("no-match-filters", "session pelican", [.checks(.failing)], Self.windowSize),
            ("narrow", "acme", [.checks(.failing), .draft(.ready)], CGSize(width: 701, height: Self.windowSize.height)),
        ]
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, text, options, size) in states {
                let model = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
                await model.refresh()
                options.forEach(model.toggle)
                model.search(for: text)
                let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: model), appearance: appearance, size: size)
                try png.write(to: folder.appendingPathComponent("search-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderLocalReviews() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rows = Fixtures.mine + Fixtures.involved
        let failures: [(String, ReviewProblem)] = [
            ("claude", .claudeMissing), ("folder", .folderMissing(path: "/Users/example/Projects/platform-api")),
            ("agent", .agentFailed(status: 1, detail: "API Error: Connection lost.")),
        ]
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, problem) in failures {
                let model = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
                await model.refresh()
                let reviews = ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake(), showing: [
                    ReviewFixtures.review(.ready, of: rows[0]), ReviewFixtures.review(.failed(problem), of: rows[1]),
                    ReviewFixtures.review(.reviewing, of: rows[3]),
                ])
                reviews.showProblem(of: rows[1].id)
                model.selection = rows[name == "agent" ? 0 : 1].id
                let size = name == "folder" ? CGSize(width: 760, height: Self.windowSize.height) : Self.windowSize
                let png = try await render(
                    AgentFixtures.shell(selection: .pullRequests, pullRequests: model, reviews: reviews), appearance: appearance, size: size
                )
                try png.write(to: folder.appendingPathComponent("reviews-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderDraftReplies() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, findings) in [("drafts", DraftReplyFixtures.drafts), ("handled", DraftReplyFixtures.handled), ("empty", [])] {
                let reviews = DraftReplyFixtures.reviews(findings)
                let github = FakeReviewComments(changes: DraftReplyFixtures.changes(head: name == "handled" ? "new" : "abc"))
                let view = DraftRepliesView(reviews: reviews, id: "p", github: github, close: {}).background(Color.background)
                let png = try await render(view, appearance: appearance, size: CGSize(width: 780, height: Self.windowSize.height))
                try png.write(to: folder.appendingPathComponent("draft-replies-\(name)-\(mode).png"))
            }
        }
    }

    @Test func renderBabysitters() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, width) in [("wide", Self.windowSize.width), ("narrow", 800)] {
                let model = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
                await model.refresh()
                var asking = BabysitFixtures.babysitter(.watching, of: Fixtures.mine[0])
                asking.sessionID = "asking"
                let babysitters = BabysitFixtures.model(showing: [
                    asking, BabysitFixtures.babysitter(.failed(.sessionEnded), of: Fixtures.mine[1]),
                ] + Fixtures.mine.dropFirst(2).prefix(1).map { BabysitFixtures.babysitter(.watching, of: $0) }) { $0 == "asking" ? .needsMe : nil }
                if name == "wide" { babysitters.showProblem(of: Fixtures.mine[1].id) }
                let reviews = ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake(), showing: [
                    ReviewFixtures.review(.ready, of: Fixtures.mine[0]),
                ])
                model.selection = Fixtures.mine[0].id
                let png = try await render(
                    AgentFixtures.shell(selection: .pullRequests, pullRequests: model, reviews: reviews, babysitters: babysitters),
                    appearance: appearance, size: CGSize(width: width, height: Self.windowSize.height)
                )
                try png.write(to: folder.appendingPathComponent("babysit-\(name)-\(mode).png"))
            }
        }
    }

    /// In the narrowest window, where long titles leave no room for the labels
    /// of the widest badges.
    @Test func renderNarrowPullRequests() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let model = PullRequestsModel(loader: FakeLoader(mine: Fixtures.mine, involved: Fixtures.involved, statuses: Fixtures.statuses))
            await model.refresh()
            model.selection = Fixtures.selectedID
            let list = NSHostingController(rootView: PullRequestsView(model: model, reviews: ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake()), babysitters: BabysitFixtures.model()))
                .sizeThatFits(in: CGSize(width: 1, height: Self.windowSize.height)).width
            let size = CGSize(width: (Size.sidebar + Size.border + list).rounded(.up), height: Self.windowSize.height)
            let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: model), appearance: appearance, size: size)
            try png.write(to: folder.appendingPathComponent("narrow-\(mode).png"))
        }
    }

    private static func failToken(_ error: GitHubError, _ model: PullRequestsModel, _ loader: FakeLoader) async {
        loader.failToken(with: error)
        await model.refresh()
    }

    /// The command palette's panel gets its shadow from the window server, so
    /// an overlay is drawn without it.
    private func render(
        _ view: some View,
        appearance: NSAppearance.Name,
        size: CGSize? = windowSize,
        overlay: ((NSWindow) -> NSView)? = nil
    ) async throws -> Data {
        let probe = NSHostingView(rootView: view)
        let size = size ?? probe.fittingSize
        let frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: frame.offsetBy(dx: -30000, dy: -30000),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        host.frame = frame
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        for _ in 0 ..< 10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        var overlaid: (view: NSView, rect: CGRect)?
        if let overlay {
            let view = overlay(window)
            host.addSubview(view)
            for _ in 0 ..< 10 {
                let rect = CommandPaletteController.frame(for: view.fittingSize, in: window)
                    .offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
                view.frame = host.convert(rect, from: nil)
                overlaid = (view, rect)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * Self.scale),
            pixelsHigh: Int(size.height * Self.scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = size
        var png: Data?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
            // Subviews of a hosting view aren't in its cached display, so moving
            // cats and the overlay are drawn on top separately.
            drawCats(in: host, to: rep)
            if let (view, rect) = overlaid, let layer = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: layer)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                layer.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
            png = rep.representation(using: .png, properties: [:])
        }
        return try #require(png)
    }

    /// In their first pose, as reduced motion shows them.
    private func drawCats(in host: NSView, to rep: NSBitmapImageRep) {
        func cats(in view: NSView) -> [MovingCatView] { view.subviews.flatMap { ($0 as? MovingCatView).map { [$0] } ?? cats(in: $0) } }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for cat in cats(in: host) {
            guard let contents = cat.layer?.contents else { continue }
            NSImage(cgImage: contents as! CGImage, size: cat.bounds.size).draw(in: cat.convert(cat.bounds, to: nil))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

private enum Fixtures {
    static let now = Date()

    static func pr(
        _ id: String, _ number: Int, _ title: String, repo: String, author: String, draft: Bool = false,
        review: ReviewStatus, checks: CheckStatus, ago: TimeInterval
    ) -> (PullRequest, PullRequestStatus) {
        let pullRequest = PullRequest(
            id: id,
            number: number,
            title: title,
            url: URL(string: "https://github.com/\(repo)/pull/\(number)")!,
            repository: repo,
            author: author,
            isDraft: draft,
            updatedAt: now.addingTimeInterval(-ago)
        )
        return (pullRequest, PullRequestStatus(review: review, checks: checks))
    }

    static var mine: [PullRequest] { mineWithStatus.map(\.0) }
    static var involved: [PullRequest] { involvedWithStatus.map(\.0) }
    static var manyInvolved: [PullRequest] { manyInvolvedWithStatus.map(\.0) }
    static let statuses = Dictionary(
        (mineWithStatus + involvedWithStatus + manyInvolvedWithStatus).map { ($0.0.id, $0.1) },
        uniquingKeysWith: { $1 }
    )

    /// What was saved three hours before.
    static var saved: PullRequestSnapshot {
        PullRequestSnapshot(
            savedAt: now.addingTimeInterval(-60 * 60 * 3),
            lists: [
                .mine: PullRequestList(PullRequestPage(pullRequests: mine, matchCount: mine.count)),
                .involved: PullRequestList(PullRequestPage(pullRequests: involved, matchCount: involved.count)),
            ],
            statuses: statuses
        )
    }

    static let selectedID = "m2"

    static let mineWithStatus = [
        pr("m1", 3, "Add rate limiting to the public search endpoint", repo: "octo-org/api", author: "you",
           review: .approved, checks: .passing, ago: 60 * 12),
        pr("m2", 418, "Refactor the session store so background refresh tokens survive app relaunches, keychain migrations and every supported platform's sandbox rules",
           repo: "acme/platform-api", author: "you", review: .changesRequested, checks: .failing, ago: 60 * 60 * 3),
        pr("m3", 57, "Sketch the settings screen", repo: "octo-org/desktop", author: "you", draft: true,
           review: .none, checks: .none, ago: 60 * 60 * 26),
    ]

    static let involvedWithStatus = [
        pr("i1", 1204, "Bump swift-format to 602.0 and fix new lint findings", repo: "acme/ios-app", author: "maria-dev",
           review: .reviewRequired, checks: .pending, ago: 60 * 5),
        pr("i2", 88, "Fix flaky checkout test on CI", repo: "acme/web", author: "jlee",
           review: .approved, checks: .passing, ago: 60 * 60 * 30),
    ]

    static let manyInvolvedWithStatus = (0 ..< 12).map { index in
        pr("many\(index)", 300 + index, "Move the billing job \(index + 1) to the new queue", repo: "acme/platform-api", author: "jlee",
           review: .reviewRequired, checks: .passing, ago: 60 * 60 * TimeInterval(index + 1))
    }
}

private struct DotfilesRenderState {
    static let home = URL(fileURLWithPath: "/Users/you")
    static let url = "git@github.com:you/dotfiles.git"
    static let repo: [String: DotfilesItem] = ["/Users/you/dotfiles": .folder, "/Users/you/dotfiles/install.sh": .file]
    static let clean: [String: FakeShell.Reply] = [
        "git rev-parse --show-toplevel": .init(output: "/Users/you/dotfiles\n"),
        "git remote get-url origin": .init(output: url + "\n"),
        "git fetch": .init(output: "From github.com:you/dotfiles\n   3f2a1c9..8d4e7b2  main       -> origin/main\n"),
        "git rev-list --left-right --count 'HEAD...@{upstream}'": .init(output: "0\t2\n"),
        "git merge --ff-only '@{upstream}'": .init(output: "Updating 3f2a1c9..8d4e7b2\nFast-forward\n zshrc     | 4 +++-\n gitconfig | 1 +\n 2 files changed, 4 insertions(+), 1 deletion(-)\n"),
        "exec /bin/zsh ./install.sh": .init(output: script),
    ]
    static let script = """
        Linking ~/.zshrc
        Linking ~/.gitconfig
        Linking ~/.config/ghostty/config
        \u{1B}[32mInstalling Homebrew bundle\u{1B}[0m
        Using git
        Using gh
        Using mise
        `brew bundle` complete! 3 Brewfile dependencies now installed.
        Done.

        """

    let name: String
    var url = DotfilesRenderState.url
    var files: [String: DotfilesItem] = DotfilesRenderState.repo
    var replies: [String: FakeShell.Reply] = DotfilesRenderState.clean
    var runs = true
    var lastRun: DotfilesRun?
    var holdOn: String?
    var launchError = false

    @MainActor
    func model() async throws -> DotfilesModel {
        let store = MemoryStore()
        if let lastRun { store.set(try JSONEncoder().encode(lastRun), forKey: DotfilesModel.lastRunKey) }
        let settings = DotfilesSettings(store: MemoryStore(), home: Self.home)
        settings.repositoryURL = url
        let shell: any StreamingProcessRunning = if let holdOn {
            HoldingShell(replies: replies, holdOn: holdOn)
        } else {
            FakeShell(replies, launchError: launchError ? CocoaError(.fileNoSuchFile) : nil)
        }
        let setup = DotfilesSetup(runner: shell, fileSystem: FakeFileSystem(files), environment: ["SHELL": "/bin/zsh"], accountShell: nil)
        let model = DotfilesModel(settings: settings, setup: setup, store: store, now: { Date().addingTimeInterval(-90) })
        if holdOn != nil {
            model.start()
            for _ in 0 ..< 200 where model.log.lines.count < 14 {
                try await Task.sleep(for: .milliseconds(5))
            }
        } else if runs {
            await model.run()
        }
        return model
    }

    static func with(_ name: String, _ overrides: [String: FakeShell.Reply]) -> DotfilesRenderState {
        DotfilesRenderState(name: name, replies: clean.merging(overrides) { $1 })
    }

    static let all: [DotfilesRenderState] = [
        DotfilesRenderState(name: "no-url", url: "", runs: false),
        DotfilesRenderState(name: "never-run", runs: false),
        DotfilesRenderState(
            name: "idle-last-run",
            runs: false,
            lastRun: DotfilesRun(finishedAt: Date().addingTimeInterval(-3 * 3600), outcome: .succeeded, syncMode: .pull)
        ),
        DotfilesRenderState(name: "running", holdOn: "exec /bin/zsh ./install.sh"),
        DotfilesRenderState(name: "success"),
        DotfilesRenderState(
            name: "success-clone",
            files: ["/Users/you/dotfiles/install.sh": .file],
            replies: clean.merging([
                "git clone -- git@github.com:you/dotfiles.git /Users/you/dotfiles": .init(output: "Cloning into '/Users/you/dotfiles'...\n"),
            ]) { $1 }
        ),
        with("not-a-repo", ["git rev-parse --show-toplevel": .init(exitCode: 128, output: "fatal: not a git repository (or any of the parent directories): .git\n")]),
        with("inside-another-repo", ["git rev-parse --show-toplevel": .init(output: "/Users/you\n")]),
        with("no-origin", ["git remote get-url origin": .init(exitCode: 2, output: "error: No such remote 'origin'\n")]),
        with("remote-mismatch", ["git remote get-url origin": .init(output: "git@github.com:someone-else/dotfiles.git\n")]),
        with("dirty", ["git status --porcelain": .init(output: " M zshrc\n M gitconfig\n?? notes.md\n")]),
        with("diverged", ["git rev-list --left-right --count 'HEAD...@{upstream}'": .init(output: "1\t2\n")]),
        with("no-upstream", ["git rev-list --left-right --count 'HEAD...@{upstream}'": .init(exitCode: 128, output: "fatal: no upstream configured for branch 'main'\n")]),
        DotfilesRenderState(
            name: "clone-failed",
            files: [:],
            replies: ["git clone -- git@github.com:you/dotfiles.git /Users/you/dotfiles": .init(
                exitCode: 128,
                output: "Cloning into '/Users/you/dotfiles'...\ngit@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n"
            )]
        ),
        with("fetch-failed", ["git fetch": .init(exitCode: 128, output: "ssh: Could not resolve hostname github.com: nodename nor servname provided, or not known\nfatal: Could not read from remote repository.\n")]),
        with("pull-failed", ["git merge --ff-only '@{upstream}'": .init(exitCode: 128, output: "fatal: cannot lock ref 'HEAD': Unable to create '/Users/you/dotfiles/.git/HEAD.lock': File exists.\n")]),
        DotfilesRenderState(name: "script-missing", files: ["/Users/you/dotfiles": .folder]),
        with("script-failed", ["exec /bin/zsh ./install.sh": .init(exitCode: 1, output: "Linking ~/.zshrc\nsudo: a terminal is required to read the password; either use the -S option to read from standard input or configure an askpass helper\nsudo: a password is required\n")]),
        with("check-failed", ["git status --porcelain": .init(exitCode: 128, output: "fatal: detected dubious ownership in repository at '/Users/you/dotfiles'\n")]),
        DotfilesRenderState(name: "shell-failed", files: ["/Users/you/dotfiles/install.sh": .file], launchError: true),
    ]
}

/// Answers like `FakeShell`, but never finishes `holdOn`, so the view stays
/// mid-run.
private final class HoldingShell: StreamingProcessRunning {
    let replies: [String: FakeShell.Reply]
    let holdOn: String

    init(replies: [String: FakeShell.Reply], holdOn: String) {
        self.replies = replies
        self.holdOn = holdOn
    }

    func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        output: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32 {
        let command = FakeShell.Call(executable: executable, arguments: arguments, environment: environment, currentDirectory: currentDirectory).command
        let reply = replies[command] ?? FakeShell.Reply()
        if command == holdOn {
            let partial = reply.output.split(separator: "\n").prefix(5).joined(separator: "\n") + "\n"
            output(Data("\(DotfilesSetup.outputMarker)\n\(partial)".utf8))
            try await Task.sleep(for: .seconds(3600))
        }
        output(Data("\(DotfilesSetup.outputMarker)\n\(reply.output)".utf8))
        return reply.exitCode
    }
}
