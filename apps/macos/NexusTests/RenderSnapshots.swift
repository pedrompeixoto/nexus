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
                // The render window has a full-size content view; a Settings window's title bar sits above its content.
                let view = SettingsView(
                    alertSettings: settings, notifier: notifier, commentWatcher: watcher,
                    agentConnection: try AgentFixtures.connection(.connected), agents: AgentFixtures.model(),
                    agentPreferences: AgentFixtures.preferences()
                ).ignoresSafeArea()
                let png = try await render(view, appearance: appearance, size: nil)
                try png.write(to: folder.appendingPathComponent("settings-\(name)-\(mode).png"))
            }
        }
    }
}

extension RenderSnapshots {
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
                let view = VStack(alignment: .leading, spacing: Spacing.xl) {
                    AgentSettings(connection: connection, agents: AgentFixtures.model(), preferences: preferences, showsPreview: preview)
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
        pullRequests: PullRequestsModel = PullRequestsModel(loader: FakeLoader([])),
        agents: AgentsModel = model(),
        connection: AgentConnection? = nil
    ) -> AppShell {
        let navigation = AppNavigation()
        navigation.selection = selection
        return AppShell(
            navigation: navigation,
            agents: agents,
            agentConnection: connection ?? (try! Self.connection(.connected)),
            agentPreferences: preferences(),
            pullRequests: pullRequests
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
        let hooks = ClaudeCodeHooks(settingsURL: folder.appendingPathComponent("settings.json"), helperURL: helper)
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
        send(.turnEnded, "atlas", cwd: "/Users/example/Projects/atlas", activity: "Reading Package.swift", minutesAgo: 8)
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
        let states: [(String, [Result<PullRequestLoad, GitHubError>], String?)] = [
            ("loaded", [.success(Fixtures.load)], Fixtures.selectedID),
            ("empty", [.success(PullRequestLoad(sections: PullRequestSections(mine: [], involved: [], reviewRequested: [])))], nil),
            ("gh-missing", [.failure(.ghNotInstalled)], nil),
            ("logged-out", [.failure(.notLoggedIn)], nil),
            ("gh-timed-out", [.failure(.ghTimedOut)], nil),
            ("network-error", [.failure(.network("The Internet connection appears to be offline."))], nil),
            ("api-error", [.failure(.api("GitHub returned HTTP 502: Server Error"))], nil),
            ("refresh-failed", [.success(Fixtures.load), .failure(.network("The request timed out."))], Fixtures.selectedID),
            ("partial-results", [.success(PullRequestLoad(sections: Fixtures.sections, partialErrors: [
                "Resource protected by organization SAML enforcement. You must grant your OAuth token access to this organization.",
            ]))], Fixtures.selectedID),
        ]

        for (name, results, selection) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let model = PullRequestsModel(loader: FakeLoader(results))
                for _ in results { await model.refresh() }
                if let selection { model.selection = selection }
                let png = try await render(AgentFixtures.shell(selection: .pullRequests, pullRequests: model), appearance: appearance)
                try png.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
            }
        }
    }

    private func render(_ view: some View, appearance: NSAppearance.Name, size: CGSize? = windowSize) async throws -> Data {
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
            png = rep.representation(using: .png, properties: [:])
        }
        return try #require(png)
    }
}

private enum Fixtures {
    static let now = Date()

    static func pr(
        _ id: String, _ number: Int, _ title: String, repo: String, author: String, draft: Bool = false,
        review: ReviewStatus, checks: CheckStatus, ago: TimeInterval
    ) -> PullRequest {
        PullRequest(
            id: id,
            number: number,
            title: title,
            url: URL(string: "https://github.com/\(repo)/pull/\(number)")!,
            repository: repo,
            author: author,
            isDraft: draft,
            review: review,
            checks: checks,
            updatedAt: now.addingTimeInterval(-ago)
        )
    }

    static let selectedID = "m2"

    static let sections = PullRequestSections(
        mine: [
            pr("m1", 3, "Add rate limiting to the public search endpoint", repo: "octo-org/api", author: "you",
               review: .approved, checks: .passing, ago: 60 * 12),
            pr("m2", 418, "Refactor the session store so background refresh tokens survive app relaunches, keychain migrations and every supported platform's sandbox rules",
               repo: "acme/platform-api", author: "you", review: .changesRequested, checks: .failing, ago: 60 * 60 * 3),
            pr("m3", 57, "Sketch the settings screen", repo: "octo-org/desktop", author: "you", draft: true,
               review: .none, checks: .none, ago: 60 * 60 * 26),
        ],
        involved: [
            pr("i1", 1204, "Bump swift-format to 602.0 and fix new lint findings", repo: "acme/ios-app", author: "maria-dev",
               review: .reviewRequired, checks: .pending, ago: 60 * 5),
            pr("i2", 88, "Fix flaky checkout test on CI", repo: "acme/web", author: "jlee",
               review: .approved, checks: .passing, ago: 60 * 60 * 30),
        ],
        reviewRequested: []
    )

    static let load = PullRequestLoad(sections: sections)
}
