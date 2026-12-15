import Foundation
import Testing
@testable import Nexus

@MainActor
struct AgentPaletteTests {
    private func model() async -> AgentsModel {
        let model = AgentsModel(
            alerts: AlertRecorder(),
            branches: FakeBranchReader(["/w/orbit": "feature/per-102-show-prs", "/w/atlas": "main"]),
            sessionList: nil
        )
        for (id, cwd, name) in [("one", "/w/orbit", "Fix the sync test"), ("two", "/w/atlas", "Explain the build")] {
            model.receive(AgentEvent(
                source: .claudeCode, sessionID: id, kind: .promptSubmitted, cwd: cwd, name: name,
                timestamp: Date(timeIntervalSince1970: id == "one" ? 2 : 1)
            ))
        }
        await model.settle()
        return model
    }

    private func preferences(workspace: String) -> AgentPreferences {
        let preferences = AgentPreferences(store: MemoryStore())
        preferences.linearWorkspaceInput = workspace
        return preferences
    }

    private func catalog(_ model: AgentsModel, workspace: String = "acme", recents: RecentItems = RecentItems(store: MemoryStore()), log: Log = Log()) -> PaletteCatalog {
        let registry = PaletteRegistry(recents: recents)
        registry.register(AgentPalette.itemSource(
            model, preferences: preferences(workspace: workspace), recents: recents,
            openURL: { log.add($0.absoluteString) }, copy: { log.add($0) }, show: { log.add("show \($0)") }
        ))
        return registry.catalog(currentScreen: .pullRequests, navigate: { _ in })
    }

    @Test func agentsAreFoundFromEveryScreenAndOpenInTheAgentsView() async throws {
        let log = Log()
        let recents = RecentItems(store: MemoryStore())
        let items = catalog(await model(), recents: recents, log: log).items
        #expect(items.map(\.title) == ["Fix the sync test", "Explain the build"])
        #expect(items.first?.detail == "Working · orbit · feature/per-102-show-prs")

        try #require(items.first).perform()
        #expect(log.entries == ["show claude-code:one"])
        #expect(recents.ids == ["agent/claude-code:one"])
    }

    @Test func anAgentsActionsOpenAndCopyItsIssue() async throws {
        let log = Log()
        let actions = try #require(catalog(await model(), log: log).items.first).actions
        #expect(actions.map(\.title) == ["Open PER-102 in Linear", "Copy Link", "Copy Branch", "Copy Session ID", "Show Folder in Finder"])
        actions.prefix(4).forEach { $0.perform() }
        let issue = "https://linear.app/acme/issue/PER-102"
        #expect(log.entries == [issue, issue, "feature/per-102-show-prs", "one"])
    }

    @Test func withoutAnIssueLinkTheBranchTakesTheCopyShortcut() async throws {
        let items = catalog(await model()).items
        let withoutIssue = try #require(items.last).actions
        #expect(withoutIssue.map(\.title) == ["Copy Branch", "Copy Session ID", "Show Folder in Finder"])
        #expect(withoutIssue.first?.shortcut == "⇧⌘C")

        let withoutWorkspace = try #require(catalog(await model(), workspace: "").items.first).actions
        #expect(withoutWorkspace.first?.title == "Copy Branch")
    }

    @Test func eachCopyOfTheAppHasItsOwnFolder() {
        #expect(AgentPaths.folder(appName: "Nexus").lastPathComponent == "Nexus")
        #expect(AgentPaths.folder(appName: nil).lastPathComponent == "Nexus")
        #expect(AgentPaths.folder(appName: "Nexus QA per-105").lastPathComponent == "Nexus QA per-105")
    }
}
