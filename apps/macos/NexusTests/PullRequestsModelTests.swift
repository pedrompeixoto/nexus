import Foundation
import Testing
@testable import Nexus

@MainActor
struct PullRequestsModelTests {
    private func sections(_ ids: [String], partialErrors: [String] = []) -> PullRequestLoad {
        PullRequestLoad(
            sections: PullRequestSections(
                mine: ids.enumerated().map { makePullRequest($0.element, updated: TimeInterval(100 - $0.offset)) },
                involved: [],
                reviewRequested: []
            ),
            partialErrors: partialErrors
        )
    }

    @Test func firstLoadSelectsTheFirstRow() async {
        let model = PullRequestsModel(loader: FakeLoader([.success(sections(["a", "b"]))]))
        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["a", "b"])
        #expect(model.selection == "a")
        #expect(model.error == nil)
        #expect(model.lastUpdated != nil)
        #expect(!model.isLoading)
    }

    @Test func refreshKeepsTheSelection() async {
        let model = PullRequestsModel(loader: FakeLoader([.success(sections(["a", "b", "c"])), .success(sections(["x", "a", "b", "c"]))]))
        await model.refresh()
        model.selection = "b"
        await model.refresh()
        #expect(model.selection == "b")
    }

    @Test func failedRefreshKeepsTheOldRowsAndShowsTheError() async {
        let model = PullRequestsModel(loader: FakeLoader([.success(sections(["a"])), .failure(.network("offline"))]))
        await model.refresh()
        await model.refresh()
        #expect(model.rows.map(\.id) == ["a"])
        #expect(model.error == .network("offline"))
    }

    @Test func firstLoadFailureHasNoRows() async {
        let model = PullRequestsModel(loader: FakeLoader([.failure(.ghNotInstalled)]))
        await model.loadIfNeeded()
        #expect(model.sections == nil)
        #expect(model.error == .ghNotInstalled)
        // A later load only happens on refresh.
        await model.loadIfNeeded()
        #expect(model.error == .ghNotInstalled)
    }

    @Test func successfulRefreshClearsTheError() async {
        let model = PullRequestsModel(loader: FakeLoader([.failure(.notLoggedIn), .success(sections([]))]))
        await model.refresh()
        await model.refresh()
        #expect(model.error == nil)
        #expect(model.sections?.isEmpty == true)
        #expect(model.selection == nil)
    }

    @Test func partialErrorsShowUntilALoadWithoutThem() async {
        let model = PullRequestsModel(loader: FakeLoader([
            .success(sections(["a"], partialErrors: ["SAML"])),
            .failure(.network("offline")),
            .success(sections(["a"])),
        ]))
        await model.refresh()
        #expect(model.partialErrors == ["SAML"])
        #expect(model.rows.map(\.id) == ["a"])
        // A failed refresh keeps the notice from the last load.
        await model.refresh()
        #expect(model.partialErrors == ["SAML"])
        await model.refresh()
        #expect(model.partialErrors.isEmpty)
    }

    @Test(arguments: [CancellationError() as any Error, URLError(.cancelled)])
    func cancelledRefreshKeepsEverything(cancellation: any Error) async {
        let model = PullRequestsModel(loader: AnyErrorLoader([
            .success(sections(["a"], partialErrors: ["SAML"])),
            .failure(cancellation),
        ]))
        await model.refresh()
        let updated = model.lastUpdated

        await model.refresh()

        #expect(model.error == nil)
        #expect(model.rows.map(\.id) == ["a"])
        #expect(model.partialErrors == ["SAML"])
        #expect(model.lastUpdated == updated)
    }

    @Test func cancelledFirstLoadLoadsAgainNextTime() async {
        let model = PullRequestsModel(loader: AnyErrorLoader([
            .failure(CancellationError()),
            .success(sections(["a"])),
        ]))
        await model.loadIfNeeded()
        #expect(model.error == nil)
        #expect(model.sections == nil)

        await model.loadIfNeeded()

        #expect(model.rows.map(\.id) == ["a"])
    }

    @Test func movesAndClampsTheSelection() async {
        let model = PullRequestsModel(loader: FakeLoader([.success(sections(["a", "b", "c"]))]))
        await model.refresh()
        model.moveSelection(by: -1)
        #expect(model.selection == "a")
        model.moveSelection(by: 1)
        model.moveSelection(by: 1)
        model.moveSelection(by: 1)
        #expect(model.selection == "c")
        model.selectFirst()
        #expect(model.selection == "a")
        model.selectLast()
        #expect(model.selection == "c")
        #expect(model.selectedPullRequest?.id == "c")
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
