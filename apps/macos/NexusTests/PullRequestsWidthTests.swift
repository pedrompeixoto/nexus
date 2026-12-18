import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// The window can't get narrower than its content, so this is how narrow the
/// list can get.
@MainActor
struct PullRequestsWidthTests {
    /// Only narrow badges are loaded, and a row with wider ones may come in
    /// the next page, so the list makes room for the widest row there can be.
    @Test func theListIsNeverNarrowerThanARow() async throws {
        let narrow = makePullRequest("i0", updated: 10000)
        let loader = FakeLoader(mine: [makePullRequest("m0", updated: 10000)], involved: [narrow], pageSize: 25)
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        let list = Self.minWidth(PullRequestsView(model: model))
        let card = list - 2 * Spacing.xxl

        for checks: CheckStatus in [.passing, .failing, .pending, .none] {
            let widest = PullRequest(
                id: "i1", number: 1, title: "A change", url: narrow.url, repository: "o/r", author: "someone",
                isDraft: true, review: .changesRequested, checks: checks, updatedAt: narrow.updatedAt
            )
            let row = PullRequestRow(pullRequest: widest, isSelected: false, showsFocus: false, open: {}, copy: {})
            #expect(Self.minWidth(row) <= card, "A row with \(checks) checks")
            #expect(Self.width(of: row, proposed: card) == card, "A row with \(checks) checks")
        }
    }

    private static func minWidth(_ view: some View) -> CGFloat {
        width(of: view, proposed: 1)
    }

    private static func width(of view: some View, proposed width: CGFloat) -> CGFloat {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2000)).width
    }
}
