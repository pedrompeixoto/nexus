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

        let widest = PullRequest(
            id: "i1", number: 1, title: "A change", url: narrow.url, repository: "o/r", author: "someone",
            isDraft: true, updatedAt: narrow.updatedAt
        )
        let statuses = [nil] + CheckStatus.allCases.map { PullRequestStatus(review: .changesRequested, checks: $0) }
        for status in statuses {
            let row = PullRequestRow(pullRequest: widest, status: status, isSelected: false, showsFocus: false, open: {}, copy: {})
            #expect(Self.minWidth(row) <= card, "A row with \(String(describing: status))")
            #expect(Self.width(of: row, proposed: card) == card, "A row with \(String(describing: status))")
        }
    }

    /// Status that arrives later must not move the rows below.
    @Test func aRowIsAsTallWhileItsStatusLoads() {
        let pr = makePullRequest("p", updated: 10000)
        let heights = ([nil] + ReviewStatus.allCases.flatMap { review in
            CheckStatus.allCases.map { PullRequestStatus(review: review, checks: $0) }
        }).map { status in
            NSHostingController(rootView: PullRequestRow(pullRequest: pr, status: status, isSelected: false, showsFocus: false, open: {}, copy: {}))
                .sizeThatFits(in: CGSize(width: 900, height: 2000)).height
        }
        #expect(Set(heights).count == 1)
    }

    private static func minWidth(_ view: some View) -> CGFloat {
        width(of: view, proposed: 1)
    }

    private static func width(of view: some View, proposed width: CGFloat) -> CGFloat {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2000)).width
    }
}
