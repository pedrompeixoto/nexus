import Foundation
import Testing
@testable import Nexus

struct PullRequestFiltersTests {
    private func filters(_ options: PullRequestFilters.Option...) -> PullRequestFilters {
        var filters = PullRequestFilters()
        options.forEach { filters.toggle($0) }
        return filters
    }

    private let pullRequest = makePullRequests("p", 1)[0]
    private let failing = PullRequestStatus(review: .approved, checks: .failing)

    @Test func choicesInAGroupWidenAndGroupsNarrow() {
        #expect(filters().matches(pullRequest, failing) == true)
        #expect(filters(.checks(.failing)).matches(pullRequest, failing) == true)
        #expect(filters(.checks(.passing)).matches(pullRequest, failing) == false)
        #expect(filters(.checks(.passing), .checks(.failing)).matches(pullRequest, failing) == true)
        #expect(filters(.checks(.failing), .review(.approved)).matches(pullRequest, failing) == true)
        #expect(filters(.checks(.failing), .review(.none)).matches(pullRequest, failing) == false)
        #expect(filters(.draft(.ready)).matches(pullRequest, failing) == true)
        #expect(filters(.draft(.draft)).matches(pullRequest, failing) == false)
        #expect(filters(.draft(.draft), .draft(.ready)).matches(pullRequest, failing) == true)
    }

    @Test func onlyWaitsForAStatusItNeeds() {
        #expect(filters().matches(pullRequest, nil) == true)
        #expect(filters(.draft(.ready)).matches(pullRequest, nil) == true)
        #expect(filters(.checks(.passing)).matches(pullRequest, nil) == nil)
        #expect(filters(.review(.approved)).matches(pullRequest, nil) == nil)
        #expect(filters(.draft(.draft), .checks(.passing)).matches(pullRequest, nil) == false)
    }

    @Test func togglesAndClears() {
        var filters = filters(.checks(.failing), .checks(.pending), .draft(.ready))
        #expect(filters.activeGroups == [.checks, .draft])
        #expect(filters.summary(of: .checks) == "CI: Failing or Pending")
        filters.toggle(.checks(.pending))
        #expect(filters.active(in: .checks) == [.checks(.failing)])
        filters.clear(.checks)
        #expect(filters.activeGroups == [.draft])
        filters.toggle(.draft(.ready))
        #expect(!filters.isActive)
    }

    @Test func survivesALaunch() {
        let store = MemoryStore()
        #expect(PullRequestFilters(store: store) == PullRequestFilters())
        let saved = filters(.checks(.none), .review(.changesRequested), .draft(.draft))
        saved.save(to: store)
        #expect(PullRequestFilters(store: store) == saved)
        store.set(Data("{".utf8), forKey: PullRequestFilters.key)
        #expect(PullRequestFilters(store: store) == PullRequestFilters())
    }
}

@MainActor struct FilteredPullRequestsModelTests {
    private let failing = PullRequestStatus(review: .none, checks: .failing)

    private func ids(_ model: PullRequestsModel, _ section: PullRequestSection) -> [String] { model[section].rows.map(\.id) }

    @Test func showsOnlyMatchesAndEveryBadgeAgrees() async {
        let loader = FakeLoader(mine: makePullRequests("m", 4), involved: makePullRequests("i", 3), statuses: ["m1": failing, "m3": failing, "i2": failing])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.toggle(.checks(.failing))
        #expect(model.rows.map(\.id) == ["m1", "m3", "i2"])
        #expect(model.rows.allSatisfy { model.status(of: $0)?.checks == .failing })
        #expect(model[.mine].countLabel == "2")
        // The palette still finds the others.
        #expect(model.loadedRows.count == 7)
        model.clearFilters()
        #expect(model.rows.count == 7)
    }

    @Test func reachesMatchesOnLaterPages() async {
        let loader = FakeLoader(mine: makePullRequests("m", 60), statuses: ["m59": failing])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.toggle(.checks(.failing))
        #expect(ids(model, .mine).isEmpty)
        #expect(model[.mine].countLabel == "0 so far")
        #expect(!model.hasNoMatches)
        while model[.mine].needsPage { await model.loadPage(of: .mine) }
        #expect(ids(model, .mine) == ["m59"])
        #expect(model[.mine].countLabel == "1")
    }

    @Test func aRowWaitsForTheStatusItsFilterNeeds() async {
        let loader = FakeLoader(mine: makePullRequests("m", 2))
        loader.failStatuses(with: GitHubError.network("offline"))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.toggle(.checks(.passing))
        #expect(model.rows.isEmpty)
        #expect(model[.mine].uncheckedCount == 2)
        #expect(!model.hasNoMatches)
        loader.failStatuses(with: nil)
        await model.refresh()
        #expect(ids(model, .mine) == ["m0", "m1"])
        #expect(model[.mine].uncheckedCount == 0)
    }

    @Test func aRefreshMovesRowsInAndOut() async {
        let loader = FakeLoader(mine: makePullRequests("m", 3), statuses: ["m0": failing, "m1": failing])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.toggle(.checks(.failing))
        model.selection = "m0"
        loader.setStatus(FakeLoader.defaultStatus, of: "m0")
        loader.setStatus(failing, of: "m2")
        await model.refresh()
        #expect(ids(model, .mine) == ["m1", "m2"])
        #expect(model.selection == "m1")
        #expect(model.statuses.count == 3)
    }

    @Test func selectsARowThatsThere() async {
        let loader = FakeLoader(mine: makePullRequests("m", 4), statuses: ["m3": failing])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        #expect(model.selection == "m0")
        model.toggle(.checks(.failing))
        #expect(model.selection == "m3")
        model.toggle(.review(.approved))
        #expect(model.selection == nil)
        #expect(model.hasNoMatches)
        model.clearFilters()
        #expect(model.selection == "m0")
        #expect(!model.hasNoMatches)
    }

    @Test func keepsFiltersBetweenLaunchesAndSavesTheWholeList() async {
        let store = MemoryStore()
        let cache = FakePullRequestCache()
        let loader = FakeLoader(mine: makePullRequests("m", 3), statuses: ["m1": failing])
        let model = PullRequestsModel(loader: loader, cache: cache, store: store)
        model.toggle(.checks(.failing))
        await model.refresh()
        #expect(ids(model, .mine) == ["m1"])
        #expect(cache.load(for: "octocat")?.lists[.mine]?.rows.count == 3)

        let next = PullRequestsModel(loader: loader, cache: cache, store: store)
        #expect(next.filters == model.filters)
        next.clearFilters(in: .checks)
        #expect(!PullRequestsModel(loader: loader, store: store).filters.isActive)
    }

    @Test func thePaletteTogglesEveryFilter() throws {
        let model = PullRequestsModel(loader: FakeLoader())
        func actions() -> [PaletteEntry] {
            PullRequestPalette.filterActions(model.filters, show: {}, toggle: model.toggle, clear: { model.clearFilters() })
        }
        #expect(actions().count == 1 + PullRequestFilters.Option.all.count)
        try #require(actions().first { $0.title == "Filter by CI: Failing" }).perform()
        #expect(model.filters.contains(.checks(.failing)))
        #expect(actions().contains { $0.title == "Remove Filter CI: Failing" })
        try #require(actions().first { $0.title == "Clear Filters" }).perform()
        #expect(!model.filters.isActive)
    }
}
