import AppKit
import SwiftUI
import Testing
@testable import Nexus

@MainActor enum ReviewFixtures {
    static let pullRequest = makePullRequest("p", updated: 1)

    static func review(_ status: Review.Status, of pr: PullRequest = pullRequest, hasSession: Bool = true) -> Review {
        Review(
            runID: UUID(), id: pr.id, target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: "abc"),
            status: status, startedAt: Date(timeIntervalSince1970: 1), root: "/clone",
            worktree: hasSession ? "/worktree" : nil, sessionID: hasSession ? "session" : nil
        )
    }

    static let all = [review(.preparing), review(.reviewing), review(.ready), review(.failed(.interrupted))]
}

@MainActor struct ReviewActionTests {
    private func review(_ status: Review.Status, hasSession: Bool = true) -> Review {
        ReviewFixtures.review(status, hasSession: hasSession)
    }

    @Test func offersTheMostUsefulActionFirst() {
        #expect(ReviewAction.available(for: nil) == [.start, .chooseFolder])
        #expect(ReviewAction.available(for: review(.preparing, hasSession: false)) == [.stop])
        #expect(ReviewAction.available(for: review(.reviewing)) == [.openSession, .stop])
        #expect(ReviewAction.available(for: review(.ready)) == [.draftReplies, .openSession, .startAgain, .remove])
        #expect(ReviewAction.available(for: review(.failed(.agentFailed(status: 1, detail: nil)))).first == .openSession)
        #expect(ReviewAction.available(for: review(.failed(.notAClone(path: "/a")), hasSession: false)) == [.chooseFolder, .start, .remove])
        #expect(ReviewAction.available(for: review(.failed(.claudeMissing), hasSession: false)) == [.start, .chooseFolder, .remove])
        #expect(ReviewAction.available(for: review(.failed(.sessionEnded))).first == .openSession)
        // Nothing to open, because it stopped before the agent started.
        #expect(ReviewAction.available(for: review(.failed(.interrupted), hasSession: false)).first == .start)
    }

    /// The window can't get shorter than its content.
    @Test(arguments: [ReviewProblem.claudeMissing, .folderMissing(path: "/Users/example/Projects/app"), .fetchFailed("fatal: no")])
    func theNoticeDoesntMakeTheWindowTall(problem: ReviewProblem) {
        let notice = ReviewsModel.Notice(reviewID: "p", repository: "acme/app", number: 1, problem: problem)
        let review = review(.failed(problem), hasSession: false)
        let banner = ReviewNoticeBanner(
            notice: notice, actions: ReviewAction.available(for: review), review: review, terminal: .terminal, perform: { _ in }, dismiss: {}
        )
        let height = NSHostingController(rootView: banner).sizeThatFits(in: .zero).height
        #expect(height < Size.windowHeight / 2)
    }

    @Test func keysDoWhatsOnOffer() {
        #expect(ReviewAction.action(for: "r", review: nil) == .start)
        #expect(ReviewAction.action(for: "r", review: review(.reviewing)) == nil)
        #expect(ReviewAction.action(for: "r", review: review(.ready)) == .startAgain)
        #expect(ReviewAction.action(for: "t", review: nil) == nil)
        #expect(ReviewAction.action(for: "t", review: review(.ready)) == .openSession)
        #expect(ReviewAction.action(for: "t", review: review(.reviewing)) == .openSession)
        #expect(ReviewAction.action(for: "d", review: review(.reviewing)) == nil)
        #expect(ReviewAction.action(for: "d", review: review(.ready)) == .draftReplies)
        #expect(ReviewAction.action(for: "x", review: nil) == nil)
        #expect(ReviewAction.action(for: "x", review: review(.reviewing)) == .stop)
        #expect(ReviewAction.action(for: "x", review: review(.ready)) == .remove)
        #expect(ReviewAction.action(for: "j", review: nil) == nil)
    }

    @Test func onlyAsksBeforeAFinishedReviewGoes() {
        #expect(ReviewAction.startAgain.asks(for: review(.ready)))
        #expect(ReviewAction.remove.asks(for: review(.ready)))
        #expect(!ReviewAction.remove.asks(for: review(.failed(.interrupted))))
        #expect(!ReviewAction.openSession.asks(for: review(.ready)))
        #expect(!ReviewAction.stop.asks(for: review(.reviewing)))
        #expect(!ReviewAction.start.asks(for: nil))
    }

    @Test func paletteHasTheSelectedPullRequestsActionsWithTheirShortcuts() {
        let pr = ReviewFixtures.pullRequest
        var performed: [ReviewAction] = []
        let entries = ReviewPalette.actions(selected: pr, review: review(.ready), terminal: .ghostty) { performed.append($0) }
        #expect(entries.map(\.title) == ["Draft Replies", "Open Review in Ghostty", "Review Again", "Remove Review"])
        #expect(entries.map(\.shortcut) == ["d", "t", "r", "x"])
        #expect(Set(entries.map(\.id)).count == entries.count)
        entries.first?.perform()
        #expect(performed == [.draftReplies])
        #expect(ReviewPalette.actions(selected: nil, review: nil, terminal: .terminal) { _ in }.isEmpty)
    }

    @Test func namesTheTerminalTheSessionIsIn() {
        var review = review(.reviewing)
        review.terminal = .ghostty
        #expect(ReviewAction.openSession.title(for: review, in: .terminal) == "Open Review in Terminal")
        review.openedAt = Date(timeIntervalSince1970: 1)
        #expect(ReviewAction.openSession.title(for: review, in: .terminal) == "Open Review in Ghostty")
        review.needsUser = true
        #expect(Badge(review).spokenLabel == "Needs me")
    }

    @Test func paletteStillReachesReviewsOfPullRequestsThatLeftTheList() {
        let entries = ReviewPalette.otherReviews([review(.ready)], terminal: .ghostty, draftReplies: { _ in }, open: { _ in }, remove: { _ in })
        #expect(entries.map(\.title) == ["Draft Replies", "Open Review in Ghostty", "Remove Review"])
        #expect(entries.allSatisfy { $0.detail == "o/r#1" })
        #expect(ReviewPalette.otherReviews([review(.reviewing)], terminal: .terminal, draftReplies: { _ in }, open: { _ in }, remove: { _ in }).map(\.title) == ["Open Review in Terminal", "Stop Review"])
    }
}
