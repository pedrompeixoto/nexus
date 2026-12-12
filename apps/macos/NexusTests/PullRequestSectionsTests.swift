import Foundation
import Testing
@testable import Nexus

struct PullRequestSectionsTests {
    @Test func involvedDropsDuplicatesBetweenInvolvesAndReviewRequested() {
        let sections = PullRequestSections(
            mine: [],
            involved: [makePullRequest("a", updated: 1), makePullRequest("b", updated: 2)],
            reviewRequested: [makePullRequest("b", updated: 2), makePullRequest("c", updated: 3)]
        )
        #expect(sections.involved.map(\.id) == ["c", "b", "a"])
    }

    @Test func noPullRequestAppearsInBothSections() {
        let sections = PullRequestSections(
            mine: [makePullRequest("mine", updated: 5)],
            involved: [makePullRequest("mine", updated: 5), makePullRequest("theirs", updated: 1)],
            reviewRequested: [makePullRequest("mine", updated: 5)]
        )
        #expect(sections.mine.map(\.id) == ["mine"])
        #expect(sections.involved.map(\.id) == ["theirs"])
        #expect(Set(sections.mine.map(\.id)).isDisjoint(with: sections.involved.map(\.id)))
    }

    @Test func mineDropsDuplicates() {
        let sections = PullRequestSections(
            mine: [makePullRequest("a", updated: 1), makePullRequest("a", updated: 1)],
            involved: [],
            reviewRequested: []
        )
        #expect(sections.mine.map(\.id) == ["a"])
    }

    @Test func bothSectionsSortNewestUpdateFirst() {
        let sections = PullRequestSections(
            mine: [makePullRequest("old", updated: 10), makePullRequest("new", updated: 30), makePullRequest("mid", updated: 20)],
            involved: [makePullRequest("x", updated: 1), makePullRequest("y", updated: 100)],
            reviewRequested: [makePullRequest("z", updated: 50)]
        )
        #expect(sections.mine.map(\.id) == ["new", "mid", "old"])
        #expect(sections.involved.map(\.id) == ["y", "z", "x"])
        #expect(sections.all.map(\.id) == ["new", "mid", "old", "y", "z", "x"])
    }

    @Test func tiesKeepAStableOrderByID() {
        let sorted = PullRequestSections.sortedByUpdate([
            makePullRequest("b", updated: 1), makePullRequest("a", updated: 1), makePullRequest("c", updated: 1),
        ])
        #expect(sorted.map(\.id) == ["a", "b", "c"])
    }

    @Test func emptyWhenBothSectionsAreEmpty() {
        #expect(PullRequestSections(mine: [], involved: [], reviewRequested: []).isEmpty)
        #expect(!PullRequestSections(mine: [], involved: [makePullRequest("a", updated: 1)], reviewRequested: []).isEmpty)
    }
}
