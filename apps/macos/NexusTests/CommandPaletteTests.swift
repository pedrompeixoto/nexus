import Foundation
import Testing
@testable import Nexus

@MainActor
struct CommandPaletteTests {
    private let pullRequests = [
        PullRequest(
            id: "a", number: 3, title: "Add rate limiting to the search endpoint",
            url: URL(string: "https://github.com/octo-org/api/pull/3")!, repository: "octo-org/api", author: "you",
            isDraft: false, review: .approved, checks: .passing, updatedAt: Date(timeIntervalSince1970: 3)
        ),
        PullRequest(
            id: "b", number: 418, title: "Refactor the session store",
            url: URL(string: "https://github.com/acme/platform/pull/418")!, repository: "acme/platform", author: "you",
            isDraft: false, review: .none, checks: .none, updatedAt: Date(timeIntervalSince1970: 2)
        ),
        PullRequest(
            id: "c", number: 88, title: "Fix flaky checkout test",
            url: URL(string: "https://github.com/acme/web/pull/88")!, repository: "acme/web", author: "someone",
            isDraft: true, review: .none, checks: .none, updatedAt: Date(timeIntervalSince1970: 1)
        ),
    ]

    private func registry(
        recents: RecentItems = RecentItems(store: MemoryStore()),
        log: Log = Log()
    ) -> PaletteRegistry {
        let registry = PaletteRegistry(recents: recents)
        let prs = pullRequests
        registry.register(.init(
            id: "pullRequests",
            screen: .pullRequests,
            items: { PullRequestPalette.items(prs, open: { log.add("open \($0.number)") }, copyLink: { log.add("copy \($0.number)") }) },
            actions: {
                PullRequestPalette.actions(
                    selected: prs[1],
                    refresh: { log.add("refresh") },
                    open: { log.add("open \($0.number)") },
                    copyLink: { log.add("copy \($0.number)") }
                )
            }
        ))
        registry.register(.init(
            id: "app",
            screen: nil,
            items: { [] },
            actions: { [.action("app/settings", title: "Settings", systemImage: "gearshape", shortcut: "⌘,") { log.add("settings") }] }
        ))
        return registry
    }

    private func model(_ registry: PaletteRegistry, screen: SidebarItem? = .pullRequests, log: Log = Log()) -> CommandPaletteModel {
        CommandPaletteModel(catalog: registry.catalog(currentScreen: screen, navigate: { log.add("go \($0.rawValue)") }))
    }

    private func perform(_ outcome: CommandPaletteModel.Outcome) -> PaletteRun? {
        guard case let .run(run) = outcome else { return nil }
        run.perform()
        return run
    }

    @Test func emptyQueryListsRecentItemsThenTheScreensActions() {
        let recents = RecentItems(store: MemoryStore())
        recents.add("pull-request/c")
        recents.add("pull-request/a")
        let model = model(registry(recents: recents))
        #expect(model.groups.map(\.title) == ["Recent", "Actions"])
        #expect(model.groups[0].rows.map(\.entry.title) == ["Add rate limiting to the search endpoint", "Fix flaky checkout test"])
        #expect(model.groups[1].rows.map(\.entry.title) == ["Refresh", "Open in Browser", "Copy Link", "Settings"])
    }

    @Test func emptyQueryLeavesOutRecentItemsThatArentLoaded() {
        let recents = RecentItems(store: MemoryStore())
        recents.add("pull-request/merged-yesterday")
        recents.add("pull-request/b")
        let model = model(registry(recents: recents))
        #expect(model.groups[0].rows.map(\.entry.id) == ["pull-request/b"])
    }

    @Test func emptyQueryShowsOnlyTheCurrentScreensActions() {
        let model = model(registry(), screen: nil)
        #expect(model.groups.map(\.title) == ["Actions"])
        #expect(model.rows.map(\.entry.title) == ["Settings"])
    }

    @Test func emptyQueryWithNothingRecentAndNoActionsListsTheScreens() {
        let model = model(PaletteRegistry(recents: RecentItems(store: MemoryStore())), screen: nil)
        #expect(model.groups.map(\.title) == ["Screens"])
        #expect(model.rows.count == SidebarItem.allCases.count)
    }

    @Test func everySidebarItemIsAScreenWithItsShortcut() {
        let log = Log()
        let catalog = registry().catalog(currentScreen: .pullRequests, navigate: { log.add("go \($0.rawValue)") })
        #expect(catalog.screens.map(\.title) == SidebarItem.allCases.map(\.title))
        #expect(catalog.screens.map(\.shortcut) == SidebarItem.allCases.map(\.shortcutHint))
        catalog.screens.first?.perform()
        #expect(log.entries == ["go \(SidebarItem.allCases[0].rawValue)"])
    }

    @Test func actionsShowTheirShortcuts() {
        let model = model(registry())
        let shortcuts = Dictionary(uniqueKeysWithValues: model.groups[0].rows.map { ($0.entry.title, $0.entry.shortcut) })
        #expect(shortcuts == ["Refresh": "⌘R", "Open in Browser": "↵", "Copy Link": "⇧⌘C", "Settings": "⌘,"])
    }

    @Test func rowHintsShowTheShortcutAndReturnOnTheSelectedRow() {
        let model = model(registry())
        let refresh = model.rows[0]
        #expect(refresh.hints(isSelected: true) == ["⌘R", "↵"])
        #expect(refresh.hints(isSelected: false) == ["⌘R"])
        let open = model.rows[1]
        #expect(open.hints(isSelected: true) == ["↵"])
    }

    @Test func findsAPullRequestByTitleRepoOrNumber() {
        let model = model(registry())
        model.query = "rate limiting"
        #expect(model.selectedRow?.entry.id == "pull-request/a")
        model.query = "acme/web"
        #expect(model.selectedRow?.entry.id == "pull-request/c")
        #expect(model.selectedRow?.detailMatches == Array(0 ..< 8))
        model.query = "418"
        #expect(model.selectedRow?.entry.id == "pull-request/b")
        #expect(model.selectedRow?.entry.detail == "acme/platform#418")
    }

    @Test func highlightsTheMatchedTitleCharacters() {
        let model = model(registry())
        model.query = "cl"
        #expect(model.selectedRow?.entry.title == "Copy Link")
        #expect(model.selectedRow?.titleMatches == [0, 5])
        #expect(model.selectedRow?.detailMatches == [])
    }

    @Test func groupsResultsByKindWithTheBestGroupFirst() {
        let model = model(registry())
        model.query = "re"
        #expect(model.groups.map(\.title) == ["Actions", "Pull requests", "Screens"])
        #expect(model.groups[0].rows.first?.entry.title == "Refresh")
        #expect(model.groups[1].rows.first?.entry.title == "Refactor the session store")
        #expect(model.groups[2].rows.map(\.entry.title) == ["Pull requests"])
    }

    @Test func ranksRowsWithinAGroup() {
        let model = model(registry())
        model.query = "fix"
        #expect(model.groups.first?.title == "Pull requests")
        #expect(model.groups.first?.rows.first?.entry.title == "Fix flaky checkout test")
    }

    @Test func searchFindsActionsOfOtherScreensOnlyWhenTheyreShowing() {
        let model = model(registry(), screen: nil)
        model.query = "refresh"
        #expect(!model.rows.contains { $0.entry.id == "pull-requests/refresh" })
    }

    @Test func capsTheResults() {
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        registry.register(.init(id: "many", screen: nil, items: {
            (0 ..< 80).map { .item("item/\($0)", group: "Things", title: "Thing \($0)", systemImage: "circle", open: {}) }
        }, actions: { [] }))
        let model = model(registry)
        model.query = "thing"
        #expect(model.rows.count == PaletteSearch.maxResults)
    }

    @Test func theFirstResultIsAlwaysSelected() {
        let model = model(registry())
        #expect(model.selectedIndex == 0)
        _ = model.handle(.down)
        _ = model.handle(.down)
        model.query = "a"
        #expect(model.selectedIndex == 0)
        #expect(model.selectedRow != nil)
        _ = model.handle(.down)
        model.query = "ac"
        #expect(model.selectedIndex == 0)
    }

    @Test func upAndDownMoveAndStopAtTheEnds() {
        let model = model(registry())
        _ = model.handle(.up)
        #expect(model.selectedIndex == 0)
        for _ in 0 ..< 10 { _ = model.handle(.down) }
        #expect(model.selectedIndex == model.rows.count - 1)
        _ = model.handle(.up)
        #expect(model.selectedIndex == model.rows.count - 2)
    }

    @Test func returnRunsTheSelectedRow() {
        let log = Log()
        let model = model(registry(log: log))
        _ = model.handle(.down)
        let run = perform(model.handle(.run))
        #expect(log.entries == ["open 418"])
        #expect(run?.recentID == nil)
    }

    @Test func returnOnAScreenNavigates() {
        let log = Log()
        let model = model(registry(), log: log)
        model.query = "pull requests"
        #expect(model.selectedRow?.entry.kind == .screen)
        _ = perform(model.handle(.run))
        #expect(log.entries == ["go pullRequests"])
    }

    @Test func returnOnAnItemRemembersItAsRecent() {
        let log = Log()
        let model = model(registry(log: log))
        model.query = "flaky"
        let run = perform(model.handle(.run))
        #expect(log.entries == ["open 88"])
        #expect(run?.recentID == "pull-request/c")
    }

    @Test func returnWithNoResultsClearsTheQuery() {
        let model = model(registry())
        model.query = "qzx"
        #expect(model.rows.isEmpty)
        guard case .handled = model.handle(.run) else {
            Issue.record("Expected the palette to stay open")
            return
        }
        #expect(model.query == "")
        #expect(model.selectedRow != nil)
    }

    @Test func escapeCloses() {
        let model = model(registry())
        model.query = "418"
        _ = model.handle(.tab)
        guard case .close = model.handle(.close) else {
            Issue.record("Expected esc to close the palette")
            return
        }
    }

    @Test func tabShowsTheSelectedItemsActions() {
        let log = Log()
        let model = model(registry(log: log))
        model.query = "418"
        _ = model.handle(.tab)
        #expect(model.actionsTarget?.id == "pull-request/b")
        #expect(model.query == "")
        #expect(model.groups.map(\.title) == ["Refactor the session store"])
        #expect(model.rows.map(\.entry.title) == ["Open in Browser", "Copy Link"])
        #expect(model.rows.map(\.entry.shortcut) == [nil, "⇧⌘C"])
        #expect(model.selectedIndex == 0)

        model.query = "copy"
        let run = perform(model.handle(.run))
        #expect(log.entries == ["copy 418"])
        #expect(run?.recentID == "pull-request/b")
    }

    @Test func tabAgainGoesBackToTheSameQueryAndSelection() {
        let model = model(registry())
        model.query = "a"
        let itemIndex = model.rows.firstIndex { $0.entry.kind == .item }!
        for _ in 0 ..< itemIndex { _ = model.handle(.down) }
        _ = model.handle(.tab)
        _ = model.handle(.tab)
        #expect(model.actionsTarget == nil)
        #expect(model.query == "a")
        #expect(model.selectedIndex == itemIndex)
        _ = model.handle(.tab)
        _ = model.handle(.backTab)
        #expect(model.actionsTarget == nil)
    }

    @Test func tabDoesNothingOnARowWithoutActions() {
        let model = model(registry())
        #expect(model.selectedRow?.entry.title == "Refresh")
        _ = model.handle(.tab)
        #expect(model.actionsTarget == nil)
        #expect(model.selectedRow?.entry.title == "Refresh")
    }

    @Test func aNewViewAddsItsItemsAndActionsWithoutChangingThePalette() {
        let log = Log()
        let registry = registry(log: log)
        registry.register(.init(
            id: "notes",
            screen: .pullRequests,
            items: { [.item("note/1", group: "Notes", title: "Standup notes", systemImage: "note.text") { log.add("note") }] },
            actions: { [.action("notes/new", title: "New Note", systemImage: "plus", shortcut: "⌘N") { log.add("new note") }] }
        ))
        let model = model(registry)
        #expect(model.groups.last?.rows.map(\.entry.title).contains("New Note") == true)
        model.query = "standup"
        #expect(model.groups.first?.title == "Notes")
        _ = perform(model.handle(.run))
        #expect(log.entries == ["note"])
    }

    @Test func pullRequestsAreFoundFromAnyScreenBeforeTheirViewAppears() async {
        let pullRequestsModel = PullRequestsModel(loader: FakeLoader([
            .success(PullRequestLoad(sections: PullRequestSections(mine: pullRequests, involved: [], reviewRequested: []))),
        ]))
        await pullRequestsModel.refresh()
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        let log = Log()
        registry.register(PullRequestPalette.itemSource(
            pullRequestsModel,
            recents: registry.recents,
            open: { log.add("open \($0.absoluteString)") },
            copy: { log.add("copy \($0)") }
        ))

        let model = model(registry, screen: nil)
        model.query = "418"
        #expect(model.selectedRow?.entry.id == "pull-request/b")
        _ = perform(model.handle(.run))
        #expect(log.entries == ["open https://github.com/acme/platform/pull/418"])
        #expect(registry.recents.ids == ["pull-request/b"])

        let again = self.model(registry, screen: nil)
        again.query = "418"
        _ = again.handle(.tab)
        _ = again.handle(.down)
        _ = perform(again.handle(.run))
        #expect(log.entries.last == "copy https://github.com/acme/platform/pull/418")
    }

    @Test func registeringTheSameSourceAgainReplacesIt() {
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        for title in ["Old", "New"] {
            registry.register(.init(id: "source", screen: nil, items: { [] }, actions: {
                [.action("a", title: title, systemImage: "circle") {}]
            }))
        }
        #expect(registry.catalog(currentScreen: nil, navigate: { _ in }).actions.map(\.title) == ["New"])
    }

    @Test func sourcesAreReadWhenThePaletteOpens() {
        var titles = ["Before"]
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        registry.register(.init(id: "live", screen: nil, items: {
            titles.map { .item("item/\($0)", group: "Things", title: $0, systemImage: "circle", open: {}) }
        }, actions: { [] }))
        titles = ["After"]
        #expect(registry.catalog(currentScreen: nil, navigate: { _ in }).items.map(\.title) == ["After"])
    }

    @Test func recentItemsKeepTheLast20NewestFirst() {
        let recents = RecentItems(store: MemoryStore())
        for id in 1 ... 25 { recents.add("\(id)") }
        #expect(recents.ids == (6 ... 25).reversed().map { "\($0)" })
    }

    @Test func emptyQueryShowsTheFiveNewestLoadedRecentItems() {
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        registry.register(.init(id: "things", screen: nil, items: {
            (1 ... 8).map { .item("thing/\($0)", group: "Things", title: "Thing \($0)", systemImage: "circle", open: {}) }
        }, actions: { [] }))
        for id in ["thing/1", "thing/2", "thing/3", "thing/4", "merged/1", "thing/5", "merged/2", "thing/6"] {
            registry.recents.add(id)
        }
        let model = model(registry, screen: nil)
        #expect(model.groups.first?.title == "Recent")
        #expect(model.groups.first?.rows.map(\.entry.id) == ["thing/6", "thing/5", "thing/4", "thing/3", "thing/2"])
    }

    @Test func recentItemsMoveARepeatToTheFront() {
        let recents = RecentItems(store: MemoryStore())
        for id in ["1", "2", "3", "1"] { recents.add(id) }
        #expect(recents.ids == ["1", "3", "2"])
    }

    @Test func recentItemsAreKeptAcrossLaunches() {
        let store = MemoryStore()
        RecentItems(store: store).add("pull-request/a")
        RecentItems(store: store).add("pull-request/b")
        #expect(RecentItems(store: store).ids == ["pull-request/b", "pull-request/a"])
    }

    @Test func recentItemsIgnoreAnUnreadableValue() {
        let store = MemoryStore()
        store.set("not json", forKey: RecentItems.key)
        #expect(RecentItems(store: store).ids == [])
    }
}

final class Log {
    private(set) var entries: [String] = []
    func add(_ entry: String) { entries.append(entry) }
}
