import Foundation
import Testing
@testable import Nexus

struct PullRequestListTests {
    private func page(
        _ pullRequests: [PullRequest],
        from updatedBy: TimeInterval? = nil,
        matching count: Int? = nil,
        next: TimeInterval? = nil,
        partialErrors: [String] = []
    ) -> PullRequestPage {
        PullRequestPage(
            start: PullRequestPageStart(updatedBy: updatedBy.map(Date.init(timeIntervalSince1970:))),
            pullRequests: pullRequests,
            matchCount: count ?? pullRequests.count,
            next: next.map { PullRequestPageStart(updatedBy: Date(timeIntervalSince1970: $0)) },
            partialErrors: partialErrors
        )
    }

    @Test func pagesStayNewestFirstWithoutDuplicates() {
        var list = PullRequestList(page([makePullRequest("a", updated: 30), makePullRequest("b", updated: 20)], matching: 4, next: 20))
        list.append(page([makePullRequest("b", updated: 20), makePullRequest("c", updated: 10)], from: 20, matching: 3, next: 10))
        list.append(page([makePullRequest("c", updated: 10), makePullRequest("d", updated: 5)], from: 10, matching: 2))
        #expect(list.rows.map(\.id) == ["a", "b", "c", "d"])
        #expect(!list.hasMore)
    }

    @Test func aPullRequestUpdatedBetweenPagesMovesUpInsteadOfRepeating() {
        var list = PullRequestList(page([makePullRequest("a", updated: 30), makePullRequest("b", updated: 20)], matching: 3, next: 20))
        list.append(page([makePullRequest("b", updated: 40), makePullRequest("c", updated: 10)], from: 20, matching: 2))
        #expect(list.rows.map(\.id) == ["b", "a", "c"])
    }

    @Test func theTotalAddsTheNewerRowsToWhatThePageMatches() {
        var list = PullRequestList(page([makePullRequest("a", updated: 30), makePullRequest("b", updated: 20)], matching: 9, next: 20))
        #expect(list.total == 9)
        // One of the pull requests that weren't loaded closed, so 7 match from b on, not 8.
        list.append(page([makePullRequest("b", updated: 20), makePullRequest("c", updated: 10)], from: 20, matching: 7, next: 10))
        #expect(list.rows.count == 3)
        #expect(list.total == 8)
    }

    @Test func theTotalIsWhatLoadedOnceNothingIsLeft() {
        let list = PullRequestList(page([makePullRequest("a", updated: 30)], matching: 5))
        #expect(list.total == 1)
        #expect(list.countLabel == "1")
    }

    @Test func theCountShowsLoadedAndTotal() {
        let list = PullRequestList(page([makePullRequest("a", updated: 30)], matching: 1216, next: 30))
        #expect(list.countLabel == "1 of 1216")
    }

    @Test func partialErrorsFromEveryPageShowOnce() {
        var list = PullRequestList(page([], next: 30, partialErrors: ["SAML"]))
        list.append(page([], from: 30, partialErrors: ["SAML", "Other"]))
        #expect(list.partialErrors == ["SAML", "Other"])
    }

    @Test func reachesTheEndOfAnOlderListOnceItsPagesPassTheOldestRow() {
        let old = PullRequestList(page([makePullRequest("a", updated: 30), makePullRequest("b", updated: 20)], matching: 9, next: 20))
        var list = PullRequestList(page([makePullRequest("new", updated: 50)], matching: 9, next: 50))
        #expect(!list.reachesEnd(of: old))
        list.append(page([makePullRequest("a", updated: 30)], from: 50, matching: 8, next: 20))
        // b, or another one updated at the same time, can still follow.
        #expect(!list.reachesEnd(of: old))
        list.append(page([makePullRequest("c", updated: 10)], from: 20, matching: 7, next: 10))
        #expect(list.reachesEnd(of: old))
        #expect(list.reachesEnd(of: nil))
    }

    @Test func tiesKeepAStableOrderByID() {
        let sorted = PullRequestList.sortedByUpdate([
            makePullRequest("b", updated: 1), makePullRequest("a", updated: 1), makePullRequest("c", updated: 1),
        ])
        #expect(sorted.map(\.id) == ["a", "b", "c"])
    }
}
