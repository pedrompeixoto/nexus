import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// The window can't get narrower than its content, so this is how narrow the
/// list can get.
@MainActor
struct PullRequestsWidthTests {
    private static let longTitle = "Keep pull requests readable when the window is as narrow as it can get"

    /// Only narrow badges are loaded, and a row with wider ones may come in
    /// the next page, so the list makes room for the widest row there can be.
    @Test func theListIsNeverNarrowerThanARow() async throws {
        let card = try await Self.narrowestList() - 2 * Spacing.xxl

        for checks: CheckStatus in [.passing, .failing, .pending, .none] {
            let row = Self.row(Self.pullRequest(isDraft: true, review: .changesRequested, checks: checks))
            #expect(Self.minWidth(row) <= card, "A row with \(checks) checks")
            #expect(Self.width(of: row, proposed: card) == card, "A row with \(checks) checks")
        }
    }

    /// Whatever its badges, a long title gets `Size.rowTitle` in the
    /// narrowest window, where the widest badges drop their labels.
    @Test func titlesStayReadableInTheNarrowestWindow() async throws {
        let rowWidth = try await Self.narrowestList() - 2 * Spacing.xxl - 2 * Spacing.md
        var droppedLabels = false

        for pr in Self.everyBadgeCombination() {
            let cache = Self.cache(for: pr)
            let placement = PullRequestRowLayout.placement(width: rowWidth, cache: cache)
            #expect(placement.textWidth >= Size.rowTitle, "\(pr.isDraft) \(pr.review) \(pr.checks)")
            #expect([cache.badges.width, cache.iconOnlyBadges.width].contains(placement.badgesWidth))
            droppedLabels = droppedLabels || placement.badgesWidth < cache.badges.width
        }
        #expect(droppedLabels, "The widest badges don't fit beside the title")
    }

    /// Badges keep their labels in a window of the default width.
    @Test func badgesKeepTheirLabelsAtTheDefaultWidth() {
        let rowWidth = Size.window - Size.sidebar - Size.border - 2 * Spacing.xxl - 2 * Spacing.md

        for pr in Self.everyBadgeCombination() {
            let cache = Self.cache(for: pr)
            #expect(cache.iconOnlyBadges.width < cache.badges.width)
            let placement = PullRequestRowLayout.placement(width: rowWidth, cache: cache)
            #expect(placement.badgesWidth == cache.badges.width, "\(pr.isDraft) \(pr.review) \(pr.checks)")
        }
    }

    /// A short title leaves its row's badges their labels, even when a long
    /// one wouldn't.
    @Test func aShortTitleKeepsTheLabels() async throws {
        let rowWidth = try await Self.narrowestList() - 2 * Spacing.xxl - 2 * Spacing.md
        let pr = Self.pullRequest(isDraft: true, review: .reviewRequired, checks: .pending, title: "Fix")
        let cache = Self.cache(for: pr)
        #expect(PullRequestRowLayout.placement(width: rowWidth, cache: cache).badgesWidth == cache.badges.width)
    }

    /// The lazy list and `ScrollPlace` need every row to have the same height,
    /// with or without the badges' labels.
    @Test func rowsKeepTheirHeight() async throws {
        let narrow = try await Self.narrowestList() - 2 * Spacing.xxl
        let wide = Size.window - Size.sidebar - Size.border - 2 * Spacing.xxl
        let heights = Set(Self.everyBadgeCombination().flatMap { pr in
            [narrow, wide].map { Self.size(of: Self.row(pr), proposed: $0).height }
        })
        #expect(heights.count == 1, "\(heights)")
    }

    /// In the narrowest window the status moves under the title, and Refresh
    /// keeps its whole label. In a window of the default width they share a line.
    @Test func refreshIsNeverCutOff() async throws {
        let narrowest = try await Self.narrowestList()
        let defaultWidth = Size.window - Size.sidebar - Size.border
        func header(_ form: PullRequestsHeader.Form) -> PullRequestsHeader {
            PullRequestsHeader(
                showsProgress: true, canRefresh: false, lastUpdated: Date(timeIntervalSinceNow: -59 * 60),
                copiedLink: false, refresh: {}, form: form
            )
        }

        #expect(Self.idealWidth(header(.stacked)) <= narrowest)
        #expect(Self.idealWidth(header(.oneLine)) <= defaultWidth)
        #expect(Self.idealWidth(header(.oneLine)) > narrowest, "Then the header needn't stack at all")
    }

    // MARK: - Helpers

    /// The width of the list in the narrowest window.
    private static func narrowestList() async throws -> CGFloat {
        let loader = FakeLoader(mine: [makePullRequest("m0", updated: 10000)], involved: [makePullRequest("i0", updated: 10000)], pageSize: 25)
        let model = PullRequestsModel(loader: loader)
        await model.refresh()
        return minWidth(PullRequestsView(model: model))
    }

    private static func everyBadgeCombination() -> [PullRequest] {
        [false, true].flatMap { isDraft in
            ReviewStatus.allCases.flatMap { review in
                CheckStatus.allCases.map { checks in pullRequest(isDraft: isDraft, review: review, checks: checks) }
            }
        }
    }

    private static func pullRequest(isDraft: Bool, review: ReviewStatus, checks: CheckStatus, title: String = longTitle) -> PullRequest {
        PullRequest(
            id: "p", number: 1, title: title, url: URL(string: "https://github.com/o/r/pull/1")!, repository: "o/r",
            author: "someone", isDraft: isDraft, review: review, checks: checks, updatedAt: Date(timeIntervalSince1970: 10000)
        )
    }

    private static func row(_ pr: PullRequest) -> PullRequestRow {
        PullRequestRow(pullRequest: pr, isSelected: false, showsFocus: false, open: {}, copy: {})
    }

    /// Measured as the row's layout measures them.
    private static func cache(for pr: PullRequest) -> PullRequestRowLayout.Cache {
        let badges = PullRequestRow.badges { iconOnly in
            if pr.isDraft { PullRequestRow.draftBadge(iconOnly: iconOnly) }
            PullRequestRow.badge(for: pr.review, iconOnly: iconOnly)
            PullRequestRow.badge(for: pr.checks, iconOnly: iconOnly)
        }
        return PullRequestRowLayout.Cache(
            icon: CGSize(width: Size.icon, height: Size.icon),
            title: CGSize(width: idealWidth(Text(pr.title).textStyle(.body)), height: 0),
            subtitle: .zero,
            badges: CGSize(width: idealWidth(badges), height: 0),
            iconOnlyBadges: CGSize(width: minWidth(badges), height: 0)
        )
    }

    private static func idealWidth(_ view: some View) -> CGFloat {
        width(of: view.fixedSize(), proposed: 1)
    }

    private static func minWidth(_ view: some View) -> CGFloat {
        width(of: view, proposed: 1)
    }

    private static func width(of view: some View, proposed width: CGFloat) -> CGFloat {
        size(of: view, proposed: width).width
    }

    private static func size(of view: some View, proposed width: CGFloat) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2000))
    }
}
