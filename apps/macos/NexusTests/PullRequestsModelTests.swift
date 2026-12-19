import Foundation
import Testing
@testable import Nexus

@MainActor
struct PullRequestsModelTests {
    private let offline = GitHubError.network("offline")

    private func ids(_ model: PullRequestsModel, _ section: PullRequestSection) -> [String] {
        model[section].rows.map(\.id)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 2000 where !condition() { try await Task.sleep(for: .milliseconds(1)) }
        try #require(condition())
    }

    // MARK: First load

    @Test func firstLoadShowsOnePageOfEachSection() async {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 60))
        let model = PullRequestsModel(loader: loader)
        await model.loadIfNeeded()
        #expect(ids(model, .mine) == ["m0", "m1", "m2"])
        #expect(model[.involved].rows.count == 25)
        #expect(model[.mine].list?.countLabel == "3")
        #expect(model[.involved].list?.countLabel == "25 of 60")
        #expect(loader.requests.count == 2)
        #expect(model.selection == "m0")
        #expect(model.error == nil)
        #expect(model.lastUpdated != nil)
        #expect(!model.isRefreshing)
    }

    @Test func aSectionShowsWithoutWaitingForTheOther() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 1), involved: makePullRequests("i", 1))
        loader.hold(.mine)
        let model = PullRequestsModel(loader: loader)
        let load = Task { await model.loadIfNeeded() }
        try await wait { model[.involved].list != nil }
        #expect(model.hasLoaded)
        #expect(!model.isEmpty)
        // Mine goes above, so its first row is the one to select.
        #expect(model.selection == nil)
        loader.release(.mine)
        await load.value
        #expect(model.rows.map(\.id) == ["m0", "i0"])
        #expect(model.selection == "m0")
    }

    @Test func aSectionPagesWithoutWaitingForTheOther() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 60), involved: makePullRequests("i", 1))
        loader.hold(.involved)
        let model = PullRequestsModel(loader: loader)
        let load = Task { await model.loadIfNeeded() }
        try await wait { model[.mine].list != nil }
        await model.loadPage(of: .mine)
        #expect(model[.mine].rows.count == 49)
        loader.release(.involved)
        await load.value
        #expect(model[.mine].rows.count == 49)
        #expect(model[.involved].rows.count == 1)
    }

    @Test func firstLoadFailureHasNoRows() async {
        let loader = FakeLoader()
        loader.failToken(with: GitHubError.ghNotInstalled)
        let model = PullRequestsModel(loader: loader)
        await model.loadIfNeeded()
        #expect(!model.hasLoaded)
        #expect(model.error == .ghNotInstalled)
        await model.loadIfNeeded()
        #expect(model.error == .ghNotInstalled)
        loader.failToken(with: nil)
        await model.refresh()
        #expect(model.error == nil)
        #expect(model.isEmpty)
        #expect(model.selection == nil)
    }

    @Test func bothFirstPagesFailingIsOneError() async {
        let loader = FakeLoader()
        loader.fail(.mine, with: offline)
        loader.fail(.involved, with: offline)
        let model = PullRequestsModel(loader: loader)
        await model.loadIfNeeded()
        #expect(!model.hasLoaded)
        #expect(model.error == offline)
    }

    @Test(arguments: PullRequestSection.allCases)
    func oneFirstPageFailingKeepsTheOtherAndRetries(failing: PullRequestSection) async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 1), involved: makePullRequests("i", 1))
        loader.fail(failing, with: offline)
        let model = PullRequestsModel(loader: loader)
        await model.loadIfNeeded()
        #expect(model.error == nil)
        #expect(model[failing].pageError == offline)
        #expect(model.rows.count == 1)
        #expect(model.selection == model.rows.first?.id)
        #expect(model.lastUpdated == nil)

        loader.fail(failing, with: nil)
        await model.loadPage(of: failing)
        #expect(model[failing].pageError == nil)
        #expect(model.rows.map(\.id) == ["m0", "i0"])
        #expect(model.lastUpdated != nil)
    }

    @Test(arguments: [CancellationError() as any Error, URLError(.cancelled)])
    func cancelledFirstLoadLoadsAgainNextTime(cancellation: any Error) async {
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        loader.fail(.involved, with: cancellation)
        let model = PullRequestsModel(loader: loader)
        await model.loadIfNeeded()
        #expect(model.error == nil)
        #expect(model[.involved].list == nil)

        loader.fail(.involved, with: nil)
        await model.loadIfNeeded()
        #expect(model[.involved].list != nil)
        #expect(model.rows.map(\.id) == ["m0"])
    }

    // MARK: Pages

    @Test func sectionsPageSeparatelyUntilNothingIsLeft() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30), involved: makePullRequests("i", 60))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        for _ in 0 ..< 5 { await model.loadPage(of: .involved) }
        #expect(ids(model, .involved) == (0 ..< 60).map { "i\($0)" })
        #expect(model[.involved].list?.countLabel == "60")
        #expect(model[.mine].list?.countLabel == "25 of 30")
        #expect(loader.requestCount(.mine) == 1)
        #expect(loader.requestCount(.involved) == 3)
    }

    @Test func changesBetweenPagesNeitherSkipNorRepeatARow() async {
        let all = makePullRequests("m", 60)
        let loader = FakeLoader(mine: all)
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        // Two loaded ones close, and one further down gets an update.
        loader.set(.mine, Array(all[2...].filter { $0.id != "m40" }) + [makePullRequest("m40", updated: 20000)])
        await model.loadPage(of: .mine)
        await model.loadPage(of: .mine)
        #expect(ids(model, .mine) == (0 ..< 60).filter { $0 != 40 }.map { "m\($0)" })
        #expect(model[.mine].list?.countLabel == "59")
    }

    @Test func aWholePageWithOneUpdateTimeDoesNotStopPaging() async {
        let loader = FakeLoader(mine: (10 ..< 40).map { makePullRequest("m\($0)", updated: 100) }, pageSize: 5)
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        while model[.mine].needsPage { await model.loadPage(of: .mine) }
        #expect(ids(model, .mine) == (10 ..< 40).map { "m\($0)" })
    }

    @Test func aFailedPageKeepsTheRowsAndRetries() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.fail(.mine, with: offline)
        await model.loadPage(of: .mine)
        #expect(model[.mine].rows.count == 25)
        #expect(model[.mine].pageError == offline)
        #expect(!model[.mine].isLoadingPage)
        #expect(model.error == nil)

        loader.fail(.mine, with: nil)
        await model.loadPage(of: .mine)
        #expect(model[.mine].rows.count == 30)
        #expect(model[.mine].pageError == nil)
    }

    @Test func aPageLoadsOnceAtATime() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 60))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.hold(.mine)
        let page = Task { await model.loadPage(of: .mine) }
        try await wait { loader.requestCount(.mine) == 2 }
        #expect(model[.mine].isLoadingPage)
        await model.loadPage(of: .mine)
        loader.release(.mine)
        await page.value
        #expect(loader.requestCount(.mine) == 2)
        #expect(model[.mine].rows.count == 49)
    }

    // MARK: Refresh

    @Test func refreshLoadsAsFarDownAsBeforeAndKeepsTheSelection() async {
        let loader = FakeLoader(mine: makePullRequests("m", 100))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        await model.loadPage(of: .mine)
        model.selection = "m48"
        loader.set(.mine, makePullRequests("new", 10, newest: 20000) + makePullRequests("m", 100))
        await model.refresh()
        #expect(model.selection == "m48")
        #expect(Array(ids(model, .mine).prefix(11)) == (0 ..< 10).map { "new\($0)" } + ["m0"])
        #expect(model[.mine].list?.total == 110)
    }

    @Test func refreshKeepsTheOldRowsUntilItIsDone() async throws {
        let loader = FakeLoader(mine: makePullRequests("old", 1))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.set(.mine, makePullRequests("new", 1))
        loader.hold(.mine)
        let refresh = Task { await model.refresh() }
        try await wait { loader.requestCount(.mine) == 2 }
        #expect(model.isRefreshing)
        #expect(ids(model, .mine) == ["old0"])
        await model.refresh()
        #expect(loader.requestCount(.mine) == 2)
        loader.release(.mine)
        await refresh.value
        #expect(ids(model, .mine) == ["new0"])
    }

    @Test func aPageAskedForBeforeARefreshIsDropped() async throws {
        let loader = FakeLoader(mine: makePullRequests("old", 30))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.hold(.mine)
        let page = Task { await model.loadPage(of: .mine) }
        try await wait { loader.requestCount(.mine) == 2 }

        loader.set(.mine, makePullRequests("new", 2, newest: 20000))
        let refresh = Task { await model.refresh() }
        try await wait { loader.requestCount(.mine) == 3 }
        #expect(!model[.mine].isLoadingPage)
        // No page loads while the list is about to be replaced.
        await model.loadPage(of: .mine)
        loader.release(.mine)
        await page.value
        await refresh.value

        #expect(loader.requestCount(.mine) == 3)
        #expect(ids(model, .mine) == ["new0", "new1"])
        #expect(model[.mine].list?.countLabel == "2")
    }

    @Test func failedRefreshKeepsTheRowsAndShowsTheError() async {
        let loader = FakeLoader(mine: makePullRequests("m", 60))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        await model.loadPage(of: .mine)
        let updated = model.lastUpdated
        loader.fail(.mine, with: offline)
        await model.refresh()
        #expect(model[.mine].rows.count == 49)
        #expect(model.error == offline)
        #expect(model.lastUpdated == updated)

        loader.fail(.mine, with: nil)
        await model.refresh()
        #expect(model.error == nil)
    }

    @Test(arguments: [CancellationError() as any Error, URLError(.cancelled)])
    func cancelledRefreshKeepsEverything(cancellation: any Error) async {
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        loader.setPartialErrors(["SAML"])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        let updated = model.lastUpdated
        loader.failToken(with: cancellation)
        await model.refresh()
        #expect(model.error == nil)
        #expect(ids(model, .mine) == ["m0"])
        #expect(model.partialErrors == ["SAML"])
        #expect(model.lastUpdated == updated)
    }

    @Test func partialErrorsShowOnceUntilARefreshWithoutThem() async {
        let loader = FakeLoader(mine: makePullRequests("m", 1), involved: makePullRequests("i", 1))
        loader.setPartialErrors(["SAML"])
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        #expect(model.partialErrors == ["SAML"])
        loader.setPartialErrors([])
        await model.refresh()
        #expect(model.partialErrors.isEmpty)
    }

    // MARK: Statuses

    @Test func rowsShowBeforeTheirStatuses() async throws {
        let approved = PullRequestStatus(review: .approved, checks: .failing)
        let loader = FakeLoader(mine: makePullRequests("m", 1), involved: makePullRequests("i", 1), statuses: ["m0": approved])
        loader.holdStatuses()
        let model = PullRequestsModel(loader: loader)
        let refresh = Task { await model.refresh() }
        try await wait { model.rows.count == 2 }
        #expect(model.statuses.isEmpty)

        loader.releaseStatuses()
        await refresh.value
        #expect(model.statuses == ["m0": approved, "i0": FakeLoader.defaultStatus])
    }

    @Test func aPagesStatusesLoadAfterIt() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        await model.loadPage(of: .mine)
        #expect(model.rows.count == 30)
        #expect(model.rows.allSatisfy { model.status(of: $0) != nil })
    }

    @Test func aRefreshKeepsTheOldStatusUntilTheNewArrives() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        let failing = PullRequestStatus(review: .approved, checks: .failing)
        loader.setStatus(failing, of: "m0")
        loader.holdStatuses()
        let refresh = Task { await model.refresh() }
        try await wait { loader.statusRequests.count == 2 }
        #expect(model.statuses["m0"] == FakeLoader.defaultStatus)

        loader.releaseStatuses()
        await refresh.value
        #expect(model.statuses["m0"] == failing)
    }

    @Test func failedStatusesKeepTheRowsAndShowTheError() async {
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        loader.failStatuses(with: offline)
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        #expect(ids(model, .mine) == ["m0"])
        #expect(model.statuses.isEmpty)
        #expect(model.statusError == offline)

        loader.failStatuses(with: nil)
        await model.refresh()
        #expect(model.statusError == nil)
        #expect(model.statuses.count == 1)
    }

    // MARK: Saved list

    private func snapshot(_ prefix: String, savedAt: Date = Date(timeIntervalSince1970: 500)) -> PullRequestSnapshot {
        let rows = makePullRequests(prefix, 2)
        return PullRequestSnapshot(
            savedAt: savedAt,
            lists: [
                .mine: PullRequestList(PullRequestPage(pullRequests: rows, matchCount: 2)),
                .involved: PullRequestList(PullRequestPage(pullRequests: [], matchCount: 0)),
            ],
            statuses: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, FakeLoader.defaultStatus) })
        )
    }

    @Test func theSavedListShowsOfflineWithItsAge() async {
        let loader = FakeLoader()
        loader.fail(.mine, with: offline)
        loader.fail(.involved, with: offline)
        let saved = snapshot("saved")
        let model = PullRequestsModel(loader: loader, cache: FakePullRequestCache(["octocat": saved]))
        await model.refresh()
        #expect(ids(model, .mine) == ["saved0", "saved1"])
        #expect(model.statuses == saved.statuses)
        #expect(model.isShowingSaved)
        #expect(model.lastUpdated == saved.savedAt)
        #expect(model.error == offline)
        #expect(model.selection == "saved0")
    }

    /// gh can hang on a keychain prompt.
    @Test func theSavedListShowsBeforeTheToken() async throws {
        let loader = FakeLoader(mine: makePullRequests("new", 1))
        loader.holdToken()
        let model = PullRequestsModel(loader: loader, cache: FakePullRequestCache(["octocat": snapshot("saved")]))
        let refresh = Task { await model.refresh() }
        try await wait { ids(model, .mine) == ["saved0", "saved1"] }

        loader.releaseToken()
        await refresh.value
        #expect(ids(model, .mine) == ["new0"])
        #expect(!model.isShowingSaved)
    }

    @Test func aRefreshSavesTheListForItsAccount() async throws {
        let cache = FakePullRequestCache()
        let loader = FakeLoader(mine: makePullRequests("m", 30), involved: makePullRequests("i", 1))
        let now = Date(timeIntervalSince1970: 900)
        let model = PullRequestsModel(loader: loader, cache: cache, now: { now })
        await model.refresh()
        await model.loadPage(of: .mine)
        await model.refresh()

        let saved = try #require(cache.snapshot(for: "octocat"))
        #expect(saved.savedAt == now)
        #expect(saved.lists[.mine]?.rows.count == PullRequestSnapshot.rowLimit)
        #expect(saved.lists[.mine]?.next != nil)
        #expect(saved.lists[.involved]?.rows.map(\.id) == ["i0"])
        #expect(saved.statuses.count == PullRequestSnapshot.rowLimit + 1)
    }

    @Test func aFailedRefreshSavesNothing() async {
        let cache = FakePullRequestCache()
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        loader.fail(.involved, with: offline)
        await PullRequestsModel(loader: loader, cache: cache).refresh()
        #expect(cache.snapshot(for: "octocat") == nil)
    }

    // MARK: Accounts

    @Test func anotherAccountNeverShowsTheOldOnesRows() async throws {
        let cache = FakePullRequestCache(["octocat": snapshot("octocats")])
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        let model = PullRequestsModel(loader: loader, cache: cache)
        await model.refresh()
        #expect(ids(model, .mine) == ["m0"])

        loader.setLogin("hubot")
        loader.fail(.mine, with: offline)
        loader.fail(.involved, with: offline)
        await model.refreshIfAccountChanged()
        #expect(model.rows.isEmpty)
        #expect(model.statuses.isEmpty)
        #expect(model.selection == nil)
        #expect(model.lastUpdated == nil)
        #expect(!model.hasLoaded)
        #expect(model.error == offline)
    }

    @Test func theSameAccountLoadsNothingAgain() async {
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        let model = PullRequestsModel(loader: loader)
        await model.refreshIfAccountChanged()
        #expect(loader.requests.isEmpty)
        await model.refresh()
        let count = loader.requests.count
        await model.refreshIfAccountChanged()
        #expect(loader.requests.count == count)
    }

    @Test func aPageForAnotherAccountLoadsItsListInstead() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.setLogin("hubot")
        loader.set(.mine, makePullRequests("new", 2))
        await model.loadPage(of: .mine)
        #expect(ids(model, .mine) == ["new0", "new1"])
    }

    @Test func anUnknownAccountSavesAndShowsNothing() async {
        let cache = FakePullRequestCache(["octocat": snapshot("saved")])
        let loader = FakeLoader(mine: makePullRequests("m", 1))
        loader.setLogin(nil)
        let model = PullRequestsModel(loader: loader, cache: cache)
        await model.refresh()
        #expect(ids(model, .mine) == ["m0"])
        #expect(cache.snapshot(for: "octocat")?.lists[.mine]?.rows.map(\.id) == ["saved0", "saved1"])
    }

    // MARK: Selection

    @Test func movesAndClampsTheSelection() async {
        let model = PullRequestsModel(loader: FakeLoader(mine: makePullRequests("m", 2), involved: makePullRequests("i", 1)))
        await model.refresh()
        model.moveSelection(by: -1)
        #expect(model.selection == "m0")
        for _ in 0 ..< 3 { model.moveSelection(by: 1) }
        #expect(model.selection == "i0")
        model.selectFirst()
        #expect(model.selection == "m0")
        model.selectLast()
        #expect(model.selection == "i0")
        #expect(model.selectedPullRequest?.id == "i0")
    }

    @Test func theNextPageLoadsBeforeTheSelectionReachesTheEnd() async {
        let model = PullRequestsModel(loader: FakeLoader(mine: makePullRequests("m", 30)))
        await model.refresh()
        model.selection = "m19"
        #expect(model.sectionToPrefetch == nil)
        model.moveSelection(by: 1)
        #expect(model.sectionToPrefetch == .mine)
    }

    @Test func movingDownWaitsForThePageInsteadOfSkippingToTheNextSection() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30), involved: makePullRequests("i", 1))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.selection = "m24"
        model.moveSelection(by: 1)
        #expect(model.selection == "m24")
        await model.loadPage(of: .mine)
        model.moveSelection(by: 1)
        #expect(model.selection == "m25")
    }

    @Test func movingDownPassesAPageThatFailed() async {
        let loader = FakeLoader(mine: makePullRequests("m", 30), involved: makePullRequests("i", 1))
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.fail(.mine, with: offline)
        await model.loadPage(of: .mine)
        model.selection = "m24"
        #expect(model.sectionToPrefetch == nil)
        model.moveSelection(by: 1)
        #expect(model.selection == "i0")
    }

    @Test(arguments: [
        (String?.none, ["a", "b"], ["a", "b"], String?.some("a")),
        ("b", ["a", "b", "c"], ["c", "b", "a"], "b"),
        ("b", ["a", "b", "c"], ["a", "c"], "c"),
        ("c", ["a", "b", "c"], ["a"], "a"),
        ("a", ["a"], [], nil),
    ] as [(String?, [String], [String], String?)])
    func reconcilesTheSelectionAfterAReload(selection: String?, old: [String], new: [String], expected: String?) {
        #expect(PullRequestsModel.reconcile(selection: selection, oldOrder: old, newOrder: new) == expected)
    }
}

struct ListKeysTests {
    private let start = Date(timeIntervalSince1970: 1000)

    @Test func movesAndOpens() {
        var keys = ListKeys()
        #expect(keys.handle(.downArrow, at: start) == .command(.down))
        #expect(keys.handle(.character("j"), at: start) == .command(.down))
        #expect(keys.handle(.upArrow, at: start) == .command(.up))
        #expect(keys.handle(.character("k"), at: start) == .command(.up))
        #expect(keys.handle(.returnKey, at: start) == .command(.open))
        #expect(keys.handle(.character("l"), at: start) == .command(.open))
        #expect(keys.handle(.character("G"), at: start) == .command(.last))
        #expect(keys.handle(.character("y"), at: start) == .command(.copy))
        #expect(keys.handle(.character("x"), at: start) == .unhandled)
    }

    @Test func ggWithinOneSecondSelectsTheFirstRow() {
        var keys = ListKeys()
        #expect(keys.handle(.character("g"), at: start) == .pending)
        #expect(keys.handle(.character("g"), at: start.addingTimeInterval(0.5)) == .command(.first))
    }

    @Test func slowGgIsDropped() {
        var keys = ListKeys()
        #expect(keys.handle(.character("g"), at: start) == .pending)
        #expect(keys.handle(.character("g"), at: start.addingTimeInterval(1.5)) == .pending)
    }

    @Test func anotherKeyCancelsTheSequence() {
        var keys = ListKeys()
        #expect(keys.handle(.character("g"), at: start) == .pending)
        #expect(keys.handle(.character("j"), at: start) == .command(.down))
        #expect(keys.handle(.character("g"), at: start) == .pending)
    }
}
