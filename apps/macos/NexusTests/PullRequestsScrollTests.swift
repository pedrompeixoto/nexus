import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// Shows the view in a window off screen, to check what only the scroll view
/// decides: when pages load, and what stays in place. A page has 12 rows, just
/// enough to fill the view, because laying out more keeps the main actor from
/// the tests that run alongside.
@MainActor
@Suite(.serialized)
struct PullRequestsScrollTests {
    @Test func aPageLoadsWhenItsRowComesIntoView() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 12)
        let harness = try await Harness(loader)
        try await harness.waitForNothingMore()
        #expect(loader.requestCount(.involved) == 1)

        harness.scrollToEnd()
        try await harness.wait { harness.rowCount == 23 }
        try await harness.waitForNothingMore()
        #expect(loader.requestCount(.involved) == 2)

        harness.scrollToEnd()
        try await harness.wait { harness.rowCount == 30 }
        #expect(loader.requestCount(.involved) == 3)
    }

    @Test func shortPagesKeepLoadingUntilTheyFillTheView() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 3)
        let harness = try await Harness(loader)
        try await harness.wait { harness.contentHeight > harness.viewportHeight + Spacing.xxl }
        try await harness.waitForNothingMore()
        #expect(harness.rowCount < 20)
    }

    @Test func aFilterFindsMatchesOnPagesNobodyScrolledTo() async throws {
        let failing = PullRequestStatus(review: .none, checks: .failing)
        let loader = FakeLoader(
            mine: makePullRequests("m", 14), involved: makePullRequests("i", 60), statuses: ["i2": failing, "i59": failing], pageSize: 12
        )
        let harness = try await Harness(loader)
        harness.model.toggle(.checks(.failing))
        try await harness.wait { !PullRequestSection.allCases.contains { harness.model[$0].needsPage || harness.model[$0].uncheckedCount > 0 } }
        #expect(harness.model.rows.map(\.id) == ["i2", "i59"])
        #expect(harness.model.selection == "i2")
    }

    @Test(arguments: [CheckStatus.passing, .none]) func theKeyboardClearsTheFilters(checks: CheckStatus) async throws {
        let harness = try await Harness(FakeLoader(involved: makePullRequests("i", 5), pageSize: 12))
        harness.model.toggle(.checks(checks))
        #expect(harness.model.hasNoMatches == (checks == .none))
        try await harness.waitForNothingMore()
        harness.press("F", keyCode: 3)
        try await harness.wait { !harness.model.filters.isActive }
        #expect(harness.rowCount == 5)
    }

    @Test func theKeyboardReviews() async throws {
        let rows = makePullRequests("i", 3)
        // Without claude, a review fails at once.
        let reviews = ReviewsModel(
            root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake(), environment: ["PATH": "/nonexistent", "HOME": "/nonexistent"], fallbackDirectories: [],
            showing: [ReviewFixtures.review(.ready, of: rows[1])]
        )
        let harness = try await Harness(FakeLoader(involved: rows, pageSize: 12), reviews: reviews)
        try await harness.waitForNothingMore()
        harness.press("r", keyCode: 15)
        try await harness.wait { reviews.notice?.problem == .claudeMissing }
        #expect(reviews["i0"]?.problem == .claudeMissing)
        try await harness.waitForNothingMore()
        harness.press("x", keyCode: 7)
        try await harness.wait { reviews["i0"] == nil }
        #expect(reviews.notice == nil)

        // A finished one only goes after asking.
        harness.press("j", keyCode: 38)
        try await harness.wait { harness.model.selection == "i1" }
        harness.press("x", keyCode: 7)
        try await harness.wait { harness.isAsking }
        #expect(reviews["i1"]?.status == .ready)
    }

    @Test func theKeyboardBabysitsOnlyMine() async throws {
        let mine = makePullRequests("m", 2)
        var asked: Set<String> = ["session"]
        let babysitters = BabysitFixtures.model(showing: [BabysitFixtures.babysitter(.watching, of: mine[1])]) { asked.contains($0) ? .needsMe : nil }
        let harness = try await Harness(FakeLoader(mine: mine, involved: makePullRequests("i", 1), pageSize: 12), babysitters: babysitters)
        try await harness.waitForNothingMore()
        // Without claude, it fails at once.
        harness.press("b", keyCode: 11)
        try await harness.wait { babysitters.notice?.problem == .claudeMissing }
        #expect(babysitters.state(of: "m0") == .stopped(.claudeMissing))
        try await harness.waitForNothingMore()
        harness.press("B", keyCode: 11, modifiers: .shift)
        try await harness.wait { babysitters.state(of: "m0") == nil }

        // With something proposed, stopping asks.
        harness.press("j", keyCode: 38)
        try await harness.wait { harness.model.selection == "m1" }
        harness.press("B", keyCode: 11, modifiers: .shift)
        try await harness.wait { harness.isAsking }
        #expect(babysitters.state(of: "m1") == .needsMe)
        asked = []
    }

    @Test func otherPeoplesPullRequestsCantBeBabysat() async throws {
        let babysitters = BabysitFixtures.model()
        let harness = try await Harness(FakeLoader(involved: makePullRequests("i", 2), pageSize: 12), babysitters: babysitters)
        try await harness.waitForNothingMore()
        harness.press("b", keyCode: 11)
        harness.press("j", keyCode: 38)
        try await harness.wait { harness.model.selection == "i1" }
        #expect(babysitters.babysitters.isEmpty)
    }

    @Test func aFailedPageWaitsForARetry() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 12)
        let harness = try await Harness(loader)
        loader.fail(.involved, with: GitHubError.unavailable(status: 502))
        harness.scrollToEnd()
        try await harness.wait { harness.model[.involved].pageError != nil }
        try await harness.waitForNothingMore()
        #expect(harness.rowCount == 12)
        #expect(loader.requestCount(.involved) == 2)
    }

    @Test func aPageRowThatFailsInFullViewStaysInFullView() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.involved)
        for _ in 0 ..< 11 { harness.press("j", keyCode: 38) }
        try await harness.wait { harness.model[.involved].isLoadingPage && harness.distanceToEnd < 2 * Spacing.xxl }
        try await harness.waitForNothingMore()
        let offset = harness.offset

        loader.failHeld(.involved, with: GitHubError.unavailable(status: 502))
        try await harness.wait { harness.offset != offset }
        try await harness.waitForNothingMore()
        let bottom = harness.offset + harness.viewportHeight
        // At the end, the list knows its height.
        harness.scrollToEnd()
        try await harness.waitForNothingMore()
        #expect(bottom >= harness.contentHeight - Spacing.xxl - 1)
    }

    @Test func aPageRowThatFailsOutOfViewScrollsNothing() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.involved)
        harness.scrollToEnd()
        try await harness.wait { harness.model[.involved].isLoadingPage }
        harness.scroll(to: 10)
        try await harness.waitForNothingMore()
        #expect(harness.offset == 10)

        loader.failHeld(.involved, with: GitHubError.unavailable(status: 502))
        try await harness.wait { harness.model[.involved].pageError != nil }
        try await harness.waitForNothingMore()
        #expect(harness.offset == 10)
    }

    /// The rows move further than the list lays out beyond the view.
    @Test func refreshKeepsTheRowsInPlaceBelowManyNewOnes() async throws {
        let all = makePullRequests("i", 60)
        let loader = FakeLoader(involved: all, pageSize: 60)
        let harness = try await Harness(loader)
        harness.scroll(to: 1000)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        loader.set(.involved, makePullRequests("new", 40, newest: 20000) + all)
        await harness.model.refresh()
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
    }

    /// The page's row goes too, so the rows below don't move by whole rows.
    @Test(arguments: [1, 2]) func theLastPageOfTheSectionAboveKeepsTheRowsInPlace(displayScale: CGFloat) async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader, displayScale: displayScale)
        loader.hold(.mine)
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].isLoadingPage }
        harness.scroll(to: 860)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        loader.release(.mine)
        try await harness.wait { harness.model[.mine].rows.count == 15 }
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
    }

    /// Mine's page row is at 697 to 729 while loading, and 22 pt taller when
    /// it fails. At 710 its top is above the view, at 735 all of it is just
    /// above, and at 860 well above.
    @Test(arguments: [710, 735, 860] as [CGFloat])
    func aPageRowAboveTheViewThatFailsOrRetriesKeepsTheRowsInPlace(offset: CGFloat) async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.mine)
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].isLoadingPage }
        harness.scroll(to: offset)
        try await harness.waitForNothingMore()
        // What shows of the page row itself changes.
        let below = max(0, 729 - offset)
        let loading = try harness.snapshot()

        loader.failHeld(.mine, with: GitHubError.unavailable(status: 502))
        try await harness.wait { harness.model[.mine].pageError != nil }
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: loading, below: below)
        let failed = try harness.snapshot()

        loader.fail(.mine, with: nil)
        loader.hold(.mine)
        let retry = Task { await harness.model.loadPage(of: .mine) }
        try await harness.wait { harness.model[.mine].isLoadingPage }
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: failed, below: below)
        let retrying = try harness.snapshot()

        loader.release(.mine)
        await retry.value
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: retrying, below: below)
    }

    /// A refresh finds no more rows than were loaded, so only the page row goes.
    @Test func aPageRowThatGoesAboveTheViewKeepsTheRowsInPlace() async throws {
        let mine = makePullRequests("m", 15)
        let loader = FakeLoader(mine: mine, involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        harness.scroll(to: 860)
        try await harness.waitForNothingMore()
        #expect(harness.model[.mine].needsPage)
        let before = try harness.snapshot()

        loader.set(.mine, Array(mine.prefix(12)))
        await harness.model.refresh()
        #expect(!harness.model[.mine].needsPage)
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
        #expect(harness.offset != 860)
    }

    /// All of the page row is in view, so it grows down into view, and the
    /// rows below make room.
    @Test func aPageRowAtTheTopOfTheViewThatFailsScrollsNothing() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.mine)
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].isLoadingPage }
        harness.scroll(to: 690)
        try await harness.waitForNothingMore()

        loader.failHeld(.mine, with: GitHubError.unavailable(status: 502))
        try await harness.wait { harness.model[.mine].pageError != nil }
        try await harness.waitForNothingMore()
        #expect(harness.offset == 690)
    }

    /// These move the rows by something else than whole rows.
    @Test(arguments: [(0, 3), (12, 0)])
    func sectionsThatFillOrEmptyKeepTheRowsBelowInPlace(mine: (before: Int, after: Int)) async throws {
        let loader = FakeLoader(mine: makePullRequests("m", mine.before), involved: makePullRequests("i", 30), pageSize: 30)
        let harness = try await Harness(loader)
        harness.scroll(to: 900)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        loader.set(.mine, makePullRequests("m", mine.after))
        await harness.model.refresh()
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
        #expect(harness.offset != 900)
    }

    @Test func aRetriedPageKeepsTheRowsBelowInPlace() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        loader.fail(.mine, with: GitHubError.unavailable(status: 502))
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].pageError != nil }
        try await harness.waitForNothingMore()
        harness.scroll(to: 860)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        loader.fail(.mine, with: nil)
        await harness.model.loadPage(of: .mine)
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
        #expect(harness.offset != 860)
    }

    @Test func aRetriedPageThatTakesAWhileKeepsTheRowsBelowInPlace() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        loader.fail(.mine, with: GitHubError.unavailable(status: 502))
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].pageError != nil }
        try await harness.waitForNothingMore()
        harness.scroll(to: 860)
        try await harness.waitForNothingMore()
        let failed = try harness.snapshot()

        loader.fail(.mine, with: nil)
        loader.hold(.mine)
        let retry = Task { await harness.model.loadPage(of: .mine) }
        try await harness.wait { harness.model[.mine].isLoadingPage }
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: failed)

        let loading = try harness.snapshot()
        loader.release(.mine)
        await retry.value
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: loading)
        #expect(harness.model[.mine].rows.count == 15)
    }

    /// A lazy list that guesses its height moves the rows, and the scroll bar,
    /// by more or less than it was scrolled.
    @Test func scrollingMovesTheRowsByTheSameDistance() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 40), involved: makePullRequests("i", 40), pageSize: 25)
        let harness = try await Harness(loader)
        // So the rows that show progress stay. They're lower than the others.
        loader.hold(.mine)
        loader.hold(.involved)
        let height = harness.contentHeight
        var last = try harness.snapshot()
        for offset in stride(from: 400, through: height - harness.viewportHeight, by: 400) {
            harness.scroll(to: offset)
            try await harness.waitForNothingMore()
            let next = try harness.snapshot()
            #expect(next.offset == offset)
            #expect(next.shows(last, movedDown: -400), "Offset \(last.offset) to \(next.offset), rows \(next.movement(since: last))")
            #expect(harness.contentHeight == height)
            last = next
        }
    }

    /// There are as many rows as before, so no section moves or changes height.
    @Test func anUpdateThatMovesARowToTheTopKeepsTheRowsInPlace() async throws {
        let all = makePullRequests("i", 30)
        let loader = FakeLoader(involved: all, pageSize: 30)
        let harness = try await Harness(loader)
        harness.scroll(to: 300)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        loader.set(.involved, [makePullRequest("i29", updated: 20000, title: "i29")] + all.dropLast())
        await harness.model.refresh()
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
        #expect(harness.offset != 300)
    }

    /// A scroll builds all the rows on screen again, so a page that moves
    /// nothing shouldn't ask for one.
    @Test func onlyRowsThatMoveAskForAScroll() {
        let rows = makePullRequests("i", 60)
        let place = ScrollPlace()
        let frame = { (top: CGFloat, count: Int) in CGRect(x: 0, y: top, width: 500, height: 50 * CGFloat(count)) }
        let involved = { (rows: ArraySlice<PullRequest>) in [PullRequestSection.involved: ScrollPlace.Section(rows: Array(rows))] }
        _ = place.rowsMoved(of: .involved, rows: Array(rows[10 ..< 40]), to: frame(100, 30))
        place.visible = 1000 ... 1600

        #expect(place.sectionsWillChange(from: involved(rows[10 ..< 40]), to: involved(rows[10...])) == nil)
        #expect(place.rowsMoved(of: .involved, rows: Array(rows[10...]), to: frame(100, 50)) == nil)

        // Ten rows more above, and then a section that much higher: back to
        // where the list still is.
        #expect(place.sectionsWillChange(from: involved(rows[10...]), to: involved(rows[...])) == 1500)
        #expect(place.rowsMoved(of: .involved, rows: rows, to: frame(-400, 60)) == 1000)
    }

    /// The view goes away with the screen, so only the model knows where the
    /// list was. A refresh meanwhile adds rows above the ones on screen.
    @Test(arguments: [false, true]) func goingBackToTheListKeepsItsPlace(refreshedMeanwhile: Bool) async throws {
        let mine = makePullRequests("m", 15)
        let loader = FakeLoader(mine: mine, involved: makePullRequests("i", 30), pageSize: 30)
        let harness = try await Harness(loader)
        for _ in 0 ..< 20 { harness.press("j", keyCode: 38) }
        try await harness.waitForNothingMore()
        // Away from where moving the selection scrolled to.
        harness.scroll(to: 925)
        try await harness.waitForNothingMore()
        #expect(harness.offset == 925)
        let selection = harness.model.selection
        let before = try harness.snapshot()

        harness.showOtherScreen()
        try await harness.wait { harness.contentHeight == 0 }
        if refreshedMeanwhile {
            loader.set(.mine, makePullRequests("new", 3, newest: 20000) + mine)
            await harness.model.refresh()
        }
        try await harness.showList()
        try await harness.waitForNothingMore()
        #expect(harness.model.selection == selection)
        try harness.expectRowsInPlace(since: before)
    }

    @Test func theKeyboardReachesBothEndsOfALongList() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 150), pageSize: 150)
        let harness = try await Harness(loader)
        harness.press("G", keyCode: 5)
        #expect(harness.model.selection == "i149")
        try await harness.wait { harness.distanceToEnd < 2 * Spacing.xxl }
        for _ in 0 ..< 2 { harness.press("g", keyCode: 5) }
        #expect(harness.model.selection == "i0")
        // Mine's header and empty text are above the first row.
        try await harness.wait { harness.offset < 150 }
    }

    @Test func refreshKeepsTheRowsInPlace() async throws {
        let all = makePullRequests("i", 30)
        let loader = FakeLoader(involved: all, pageSize: 12)
        let harness = try await Harness(loader)
        harness.scroll(to: 200)
        try await harness.waitForNothingMore()
        let before = try harness.snapshot()

        // Three come in above the rows on screen, and the selected one closes.
        loader.set(.involved, makePullRequests("new", 3, newest: 20000) + all.dropFirst())
        await harness.model.refresh()
        #expect(harness.rowCount == 23)
        try await harness.waitForNothingMore()
        try harness.expectRowsInPlace(since: before)
    }

    @Test func refreshAtTheTopShowsTheNewRows() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        let height = harness.contentHeight
        loader.set(.involved, makePullRequests("new", 3, newest: 20000) + makePullRequests("i", 12))
        await harness.model.refresh()
        try await harness.wait { harness.contentHeight > height }
        try await harness.waitForNothingMore()
        #expect(harness.offset == 0)
        #expect(harness.model.selection == "i0")
    }

    @Test func movingDownWithTheKeyboardLoadsThePageAndShowsItsProgress() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 30), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.involved)
        for _ in 0 ..< 15 { harness.press("j", keyCode: 38) }
        #expect(harness.model.selection == "i11")
        try await harness.wait { harness.model[.involved].isLoadingPage }
        // The page's row is below the last pull request, so showing it
        // scrolls to within the list's margins of the end.
        try await harness.wait { harness.distanceToEnd < 2 * Spacing.xxl }

        loader.release(.involved)
        try await harness.wait { harness.rowCount == 23 }
        harness.press("j", keyCode: 38)
        #expect(harness.model.selection == "i12")
    }
}

/// Typing in the search field. After a test that typed, xcodebuild can take 13
/// more seconds to finish, so `test_app.sh` runs these with all the other tests
/// and not in a slower scroll group.
@MainActor
@Suite(.serialized)
struct PullRequestsTypingTests {
    @Test func theKeyboardSearches() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 60), pageSize: 12)
        let harness = try await Harness(loader)
        harness.scroll(to: 200)
        try await harness.waitForNothingMore()
        harness.press("/", keyCode: 44)
        try await harness.wait { harness.isTyping }
        // Letters type, also those the list has keys for.
        for key in ["i", "5"] { harness.press(key, keyCode: 0) }
        try await harness.wait { harness.model.query.text == "i5" }
        // Pages load until the matches fill the view.
        try await harness.wait { harness.contentHeight > harness.viewportHeight + Spacing.xxl && harness.rowCount > 3 }
        try await harness.waitForNothingMore()
        #expect(harness.model.rows.allSatisfy { $0.title.contains("i5") })
        #expect(harness.model.selection == "i5")
        #expect(harness.isTyping)
        #expect(harness.offset == 0)
        // The list moves from the field.
        harness.press("\u{F701}", keyCode: 125)
        try await harness.wait { harness.model.selection == "i50" }
        harness.press("\u{E}", ignoringModifiers: "n", keyCode: 45, modifiers: .control)
        try await harness.wait { harness.model.selection == "i51" }
        #expect(harness.model.query.text == "i5")

        // esc leaves the field, then clears the search.
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { !harness.isTyping }
        #expect(harness.model.query.text == "i5")
        harness.press("j", keyCode: 38)
        try await harness.wait { harness.model.selection == "i52" }
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { !harness.model.query.isActive }
        #expect(harness.model.selection == "i52")
    }

    @Test func typingGoesOnWhenNothingMatches() async throws {
        let harness = try await Harness(FakeLoader(involved: makePullRequests("i", 5), pageSize: 12))
        harness.press("/", keyCode: 44)
        try await harness.wait { harness.isTyping }
        harness.press("z", keyCode: 6)
        try await harness.wait { harness.model.hasNoMatches }
        try await harness.waitForNothingMore()
        #expect(harness.isTyping)
        harness.press("\u{7F}", keyCode: 51)
        harness.press("i", keyCode: 34)
        try await harness.wait { harness.rowCount == 5 }
        try await harness.waitForNothingMore()
        #expect(harness.isTyping)

        harness.press("z", keyCode: 6)
        try await harness.wait { harness.model.hasNoMatches }
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { !harness.isTyping }
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { harness.rowCount == 5 }
        try await harness.waitForNothingMore()
        harness.press("j", keyCode: 38)
        try await harness.wait { harness.model.selection == "i1" }
    }
}

/// Whether moving the selection scrolls all of the selected row into view. Apart
/// from the tests above, so `test_app.sh` can run both at the same time.
@MainActor
@Suite(.serialized)
struct PullRequestsSelectionScrollTests {
    @Test func movingOneRowAtATimeShowsTheWholeSelectedRow() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 22), pageSize: 25)
        let harness = try await Harness(loader)
        for (key, keyCode) in [("j", UInt16(38)), ("k", 40)] {
            for _ in 0 ..< 24 {
                harness.press(key, keyCode: keyCode)
                try await harness.waitForNothingMore()
                try harness.expectWholeSelectedRow("after \(key)")
            }
        }
    }

    /// The burst starts the next page, which takes a while.
    @Test(arguments: [1, 2] as [CGFloat], 5 ... 16)
    func aBurstOfMovesShowsTheWholeSelectedRow(displayScale: CGFloat, presses: Int) async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 60), pageSize: 14)
        let harness = try await Harness(loader, displayScale: displayScale)
        loader.hold(.involved)
        for _ in 0 ..< presses { harness.press("j", keyCode: 38) }
        try await harness.waitForNothingMore()
        try harness.expectWholeSelectedRow("while the page loads")

        loader.release(.involved)
        try await harness.waitForNothingMore()
        try harness.expectWholeSelectedRow("after the page")
    }

    /// The same place as the last move scrolled to, after scrolling away.
    @Test func movingBringsBackARowThatWasScrolledAway() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 22), pageSize: 25)
        let harness = try await Harness(loader)
        for _ in 0 ..< 12 { harness.press("j", keyCode: 38) }
        try await harness.waitForNothingMore()
        for (away, key, keyCode) in [(CGFloat(0), "j", UInt16(38)), (898, "k", 40), (0, "j", 38)] {
            harness.scroll(to: away)
            try await harness.waitForNothingMore()
            harness.press(key, keyCode: keyCode)
            try await harness.waitForNothingMore()
            try harness.expectWholeSelectedRow("after \(key) from \(away)")
        }
    }

    @Test func bothEndsShowTheWholeSelectedRow() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 3), involved: makePullRequests("i", 150), pageSize: 50)
        let harness = try await Harness(loader)
        for _ in 0 ..< 4 {
            harness.press("G", keyCode: 5)
            try await harness.waitForNothingMore()
            try harness.expectWholeSelectedRow("after G")
        }
        for _ in 0 ..< 2 { harness.press("g", keyCode: 5) }
        try await harness.waitForNothingMore()
        try harness.expectWholeSelectedRow("after gg")
    }
}

/// Stays off screen, because it has no title bar. macOS moves other windows on
/// screen, where the pointer may be over a row and highlight it.
private final class OffscreenWindow: NSWindow {
    /// Where rows land is rounded to pixels, so a test shouldn't depend on the
    /// display it runs on.
    var displayScale: CGFloat = 1

    override var canBecomeKey: Bool { true }

    override var backingScaleFactor: CGFloat { displayScale }
}

/// Pull requests, or another screen in its place, as in the app.
private struct Screens: View {
    @Observable final class Shown {
        var list = true
    }

    let model: PullRequestsModel
    let reviews: ReviewsModel
    let babysitters: BabysitterModel
    let shown: Shown

    /// The window keeps its size, as the app's detail column does.
    var body: some View {
        Group {
            if shown.list {
                PullRequestsView(model: model, reviews: reviews, babysitters: babysitters)
            } else {
                Text("Another screen")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
private final class Harness {
    let model: PullRequestsModel
    private let loader: FakeLoader
    private let window: OffscreenWindow
    private let shown = Screens.Shown()
    /// Every offset the list scrolled to.
    private var offsets: [CGFloat] = []
    private var scrolling: (any NSObjectProtocol)?

    init(
        _ loader: FakeLoader, displayScale: CGFloat = 1, reviews: ReviewsModel = ReviewsModel(root: nil, clones: CloneFolders(store: MemoryStore()), terminals: .fake()),
        babysitters: BabysitterModel = BabysitFixtures.model()
    ) async throws {
        self.loader = loader
        model = PullRequestsModel(loader: loader)
        await model.refresh()
        window = OffscreenWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: 800, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.displayScale = displayScale
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Screens(model: model, reviews: reviews, babysitters: babysitters, shown: shown))
        window.makeKeyAndOrderFront(nil)
        try await wait { self.contentHeight > 0 }
        observeScrolling()
    }

    func showOtherScreen() {
        shown.list = false
    }

    /// With a new scroll view, so this follows that one.
    func showList() async throws {
        shown.list = true
        try await wait { self.contentHeight > 0 }
        observeScrolling()
    }

    private func observeScrolling() {
        scrolling.map(NotificationCenter.default.removeObserver)
        scrolling = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView?.contentView, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.offsets.last != self.offset else { return }
                self.offsets.append(self.offset)
            }
        }
    }

    isolated deinit {
        scrolling.map(NotificationCenter.default.removeObserver)
        window.close()
    }

    var rowCount: Int { model[.involved].rows.count }
    var offset: CGFloat { scrollView?.contentView.bounds.minY ?? 0 }
    var viewportHeight: CGFloat { scrollView?.contentView.bounds.height ?? 0 }
    var contentHeight: CGFloat { scrollView?.documentView?.frame.height ?? 0 }

    var distanceToEnd: CGFloat { contentHeight - offset - viewportHeight }

    /// Fails after a time no machine should need, so a slow one only waits longer.
    func wait(sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < end, sourceLocation: sourceLocation)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// What's on screen in the list, without its scroll bar.
    struct Snapshot {
        let offset: CGFloat
        /// One for each line of pixels, from the top.
        let lines: [Data]
        let scale: CGFloat

        /// Whether these are the rows of `old`, moved down by `distance`, from
        /// `top` points below the top of the view.
        func shows(_ old: Snapshot, movedDown distance: CGFloat, below top: CGFloat = 0) -> Bool {
            let move = Int(distance * scale)
            return (max(Int(top * scale), -move) ..< min(lines.count, lines.count - move)).allSatisfy {
                Self.matches(old.lines[$0], lines[$0 + move])
            }
        }

        /// For a failure's message, since it takes a while.
        func movement(since old: Snapshot, below top: CGFloat = 0) -> String {
            let distances = (0 ... lines.count * 3 / 4).lazy.flatMap { [CGFloat($0), -CGFloat($0)] }.map { $0 / scale }
            return distances.first { shows(old, movedDown: $0, below: top) }.map { "moved \($0) pt down" } ?? "changed, or moved out of view"
        }

        /// An icon's edge can differ by 1 in 255, depending on where it's drawn.
        private static func matches(_ a: Data, _ b: Data) -> Bool {
            a == b || zip([UInt8](a), [UInt8](b)).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
        }
    }

    /// Also forgets the offsets so far.
    func snapshot() throws -> Snapshot {
        offsets = []
        let view = try #require(scrollView?.contentView)
        var visible = view.bounds
        visible.size.width -= Spacing.xxl
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: visible))
        view.cacheDisplay(in: visible, to: image)
        let bytes = try #require(image.bitmapData)
        return Snapshot(
            offset: offset,
            lines: (0 ..< image.pixelsHigh).map { Data(bytes: bytes + $0 * image.bytesPerRow, count: image.bytesPerRow) },
            scale: CGFloat(image.pixelsHigh) / visible.height
        )
    }

    /// The same picture from `top` down, after scrolling at most once.
    func expectRowsInPlace(
        since before: Snapshot, below top: CGFloat = 0, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let offsets = offsets
        let after = try snapshot()
        let inPlace = after.shows(before, movedDown: 0, below: top)
        #expect(inPlace && offsets.count <= 1, """
            Rows \(inPlace ? "in place" : after.movement(since: before, below: top)), offset \(before.offset) to \(after.offset) \
            by way of \(offsets), display scale \(after.scale)
            """, sourceLocation: sourceLocation)
    }

    /// The selected row has a focus ring around it. Both its top and bottom
    /// edges have to be on screen, in full.
    func expectWholeSelectedRow(_ when: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let view = try #require(scrollView?.contentView)
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        let scale = CGFloat(image.pixelsHigh) / view.bounds.height
        // In the middle of the row, only the ring is purple, whatever the
        // display's color profile makes of it.
        let column = image.pixelsWide / 2
        let ring = (0 ..< image.pixelsHigh).filter { y in
            guard let color = image.colorAt(x: column, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.blueComponent - color.greenComponent > 0.2
        }
        let thickness = Int(2 * Size.focusRing * scale)
        // The card's border covers the outer line of its last row's ring.
        let border = Int(Size.border * scale)
        #expect(
            (thickness - border ... thickness).contains(ring.count) && CGFloat((ring.last ?? 0) - (ring.first ?? 0)) > Size.row * scale,
            "\(model.selection ?? "none") \(when): ring at \(ring) of \(image.pixelsHigh), offset \(offset)",
            sourceLocation: sourceLocation
        )
    }

    /// Waits until no page has been asked for, and nothing has moved, in 10 checks in a row.
    func waitForNothingMore() async throws {
        var last = (requests: -1, height: CGFloat(0), offset: CGFloat(0))
        var quietChecks = 0
        try await wait {
            let now = (requests: loader.requests.count, height: contentHeight, offset: offset)
            quietChecks = now == last ? quietChecks + 1 : 0
            last = now
            return quietChecks == 10
        }
    }

    func scroll(to offset: CGFloat) {
        guard let scrollView else { return }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func scrollToEnd() {
        scroll(to: contentHeight - viewportHeight)
    }

    var isAsking: Bool { window.attachedSheet != nil }

    /// A text field has focus.
    var isTyping: Bool { window.firstResponder is NSText }

    func press(
        _ characters: String, ignoringModifiers: String? = nil, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []
    ) {
        window.sendEvent(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoringModifiers ?? characters,
            isARepeat: false,
            keyCode: keyCode
        )!)
    }

    private var scrollView: NSScrollView? { Self.scrollView(in: window.contentView) }

    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scrollView = view as? NSScrollView { return scrollView }
        return view.subviews.lazy.compactMap { Self.scrollView(in: $0) }.first
    }
}
