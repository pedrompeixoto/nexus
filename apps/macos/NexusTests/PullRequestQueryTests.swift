import Foundation
import Testing
@testable import Nexus

struct PullRequestQueryTests {
    private let pullRequest = PullRequest(
        id: "p", number: 418, title: "Fix the Café menu", url: URL(string: "https://github.com/acme/ios-app/pull/418")!,
        repository: "acme/ios-app", author: "maria-dev", isDraft: false, updatedAt: .now
    )

    @Test(arguments: [
        "", "  ", "caf", "CAFÉ", "cafe menu", "menu fix", "ios", "acme/ios-app", "418", "#418", "ios-app#41", "maria", "@maria-dev", "ios fix maria 418",
    ])
    func matchesPartsOfTheTitleRepoNumberAndAuthor(text: String) {
        #expect(PullRequestQuery(text).matches(pullRequest))
    }

    @Test(arguments: ["coffee", "fix coffee", "419", "#18", "@dev", "menuacme"])
    func leavesOutTheRest(text: String) {
        #expect(!PullRequestQuery(text).matches(pullRequest))
    }

    @Test func asksGitHubForWholeWords() {
        #expect(PullRequestQuery(" fix  Café ").gitHubText == #""fix" "Café" in:title"#)
        #expect(PullRequestQuery("#418").gitHubText == #""418""#)
        #expect(PullRequestQuery("fix 418").gitHubText == #""fix" "418""#)
        #expect(PullRequestQuery("  ").gitHubText == nil)
        #expect(PullRequestQuery(#""\"#).gitHubText == nil)
    }

    @Test func nothingTypedChangesWhichPullRequestsGitHubSearches() {
        #expect(PullRequestQuery(#"is:closed" OR author:x"#).gitHubText == #""is:closed" "OR" "author:x" in:title"#)
        #expect(
            GitHubPullRequestSearch.query(for: .involved, matching: PullRequestQuery("fix").gitHubText)
                == #"is:pr is:open -author:@me (involves:@me OR review-requested:@me) "fix" in:title sort:updated-desc"#
        )
    }
}

@MainActor struct SearchedPullRequestsModelTests {
    private func titled(_ id: String, _ title: String, updated: TimeInterval) -> PullRequest {
        makePullRequest(id, updated: updated, title: title)
    }

    /// 60 in Involved, of which the 3rd and the 59th are about a login.
    private func loader(statuses: [PullRequest.ID: PullRequestStatus] = [:]) -> FakeLoader {
        var involved = makePullRequests("i", 60)
        involved[2] = titled("early", "Fix the login", updated: 9998)
        involved[58] = titled("late", "Move the login", updated: 9942)
        return FakeLoader(mine: makePullRequests("m", 3), involved: involved, statuses: statuses)
    }

    @Test func filtersLoadedRowsAtOnceThenAsksGitHub() async {
        let loader = loader()
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.search(for: "login")
        #expect(model.rows.map(\.id) == ["early"])
        #expect(model.selection == "early")
        #expect(model[.involved].countLabel == "1 so far")

        await model.findMatches()
        #expect(model.rows.map(\.id) == ["early", "late"])
        #expect(model.selection == "early")
        #expect(model.statuses["late"] == FakeLoader.defaultStatus)
        // Mine is all loaded.
        #expect(loader.searches == [FakeLoader.Search(section: .involved, text: #""login" in:title"#)])
        #expect(loader.requestCount(.involved) == 1)
    }

    @Test func pagesThatLoadLaterDontRepeatWhatGitHubFound() async {
        let model = PullRequestsModel(loader: loader())
        await model.refresh()
        model.search(for: "login")
        await model.findMatches()
        while model[.involved].needsPage { await model.loadPage(of: .involved) }
        #expect(model.rows.map(\.id) == ["early", "late"])
        #expect(model[.involved].countLabel == "2")
        model.search(for: "")
        #expect(model[.involved].rows.count == 60)
    }

    @Test func worksWithFilters() async {
        let failing = PullRequestStatus(review: .none, checks: .failing)
        let model = PullRequestsModel(loader: loader(statuses: ["late": failing, "i5": failing]))
        await model.refresh()
        model.toggle(.checks(.failing))
        #expect(model.rows.map(\.id) == ["i5"])
        model.search(for: "login")
        #expect(model.rows.isEmpty)
        await model.findMatches()
        #expect(model.rows.map(\.id) == ["late"])
        #expect(model.selection == "late")
        model.clearFilters()
        #expect(model.rows.map(\.id) == ["early", "late"])
    }

    @Test func anAnswerForAnOlderSearchIsDropped() async throws {
        let loader = loader()
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        loader.holdSearches()
        model.search(for: "login")
        let search = Task { await model.findMatches() }
        while loader.searches.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        model.search(for: "log")
        loader.releaseSearches()
        await search.value
        #expect(model.rows.map(\.id) == ["early"])
    }

    @Test func aRefreshSearchesGitHubAgain() async {
        let loader = loader()
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.search(for: "login")
        await model.findMatches()
        // The late one closes, and another is found.
        var involved = makePullRequests("i", 60)
        involved[50] = titled("other", "Test the login", updated: 9950)
        loader.set(.involved, involved)
        await model.refresh()
        #expect(model.rows.map(\.id) == ["other"])
    }

    @Test func noMatchesOnlyOnceEverythingLoaded() async {
        let model = PullRequestsModel(loader: loader())
        await model.refresh()
        model.search(for: "nothing like this")
        #expect(model.rows.isEmpty && !model.hasNoMatches)
        while model[.involved].needsPage { await model.loadPage(of: .involved) }
        #expect(model.hasNoMatches)
        model.search(for: "")
        #expect(!model.hasNoMatches)
        #expect(model.selection == "m0")
    }

    @Test func clearingKeepsTheSelectedMatch() async {
        let model = PullRequestsModel(loader: loader())
        await model.refresh()
        model.search(for: "login")
        model.search(for: "")
        #expect(model.selection == "early")
    }

    @Test func theSameSearchAgainKeepsTheSelection() async {
        let model = PullRequestsModel(loader: loader())
        await model.refresh()
        model.search(for: "i1")
        model.moveSelection(by: 1)
        let selection = model.selection
        #expect(selection != model.rows.first?.id)
        model.search(for: "i1")
        #expect(model.selection == selection)
    }

    @Test func anotherAccountNeverSeesWhatWasFound() async {
        let loader = loader()
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        model.search(for: "login")
        await model.findMatches()
        loader.setLogin("other")
        loader.set(.involved, makePullRequests("o", 60))
        await model.refresh()
        #expect(model.rows.isEmpty)
    }

    @Test func paletteOffersTheSearch() {
        #expect(PullRequestPalette.searchActions(isSearching: false, focus: {}, clear: {}).map(\.title) == ["Search…"])
        #expect(PullRequestPalette.searchActions(isSearching: true, focus: {}, clear: {}).map(\.title) == ["Search…", "Clear Search"])
    }
}
