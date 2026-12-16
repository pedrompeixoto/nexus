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
        let picture = try harness.picture()

        loader.set(.involved, makePullRequests("new", 40, newest: 20000) + all)
        await harness.model.refresh()
        try await harness.wait { harness.offset != 1000 }
        try await harness.waitForNothingMore()
        #expect(try harness.picture() == picture)
    }

    /// The page's row goes too, so the rows below don't move by whole rows.
    @Test func theLastPageOfTheSectionAboveKeepsTheRowsInPlace() async throws {
        let loader = FakeLoader(mine: makePullRequests("m", 15), involved: makePullRequests("i", 12), pageSize: 12)
        let harness = try await Harness(loader)
        loader.hold(.mine)
        harness.scroll(to: 400)
        try await harness.wait { harness.model[.mine].isLoadingPage }
        harness.scroll(to: 860)
        try await harness.waitForNothingMore()
        let picture = try harness.picture()

        loader.release(.mine)
        try await harness.wait { harness.model[.mine].rows.count == 15 && harness.offset != 860 }
        try await harness.waitForNothingMore()
        #expect(try harness.picture() == picture)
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
        let picture = try harness.picture()

        // Three come in above the rows on screen, and the selected one closes.
        loader.set(.involved, makePullRequests("new", 3, newest: 20000) + all.dropFirst())
        await harness.model.refresh()
        #expect(harness.rowCount == 23)
        try await harness.wait { harness.offset != 200 }
        try await harness.waitForNothingMore()
        #expect(try harness.picture() == picture)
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

@MainActor
private final class Harness {
    let model: PullRequestsModel
    private let loader: FakeLoader
    private let window: NSWindow

    init(_ loader: FakeLoader) async throws {
        self.loader = loader
        model = PullRequestsModel(loader: loader)
        await model.refresh()
        window = NSWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PullRequestsView(model: model))
        window.makeKeyAndOrderFront(nil)
        try await wait { self.contentHeight > 0 }
    }

    isolated deinit { window.close() }

    var rowCount: Int { model[.involved].rows.count }
    var offset: CGFloat { scrollView?.contentView.bounds.minY ?? 0 }
    var viewportHeight: CGFloat { scrollView?.contentView.bounds.height ?? 0 }
    var contentHeight: CGFloat { scrollView?.documentView?.frame.height ?? 0 }

    var distanceToEnd: CGFloat { contentHeight - offset - viewportHeight }

    /// Fails after a time no machine should need, so a slow one only waits longer.
    func wait(until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < end)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// What's on screen in the list, without its scroll bar.
    func picture() throws -> Data {
        let view = try #require(scrollView?.contentView)
        var visible = view.bounds
        visible.size.width -= Spacing.xxl
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: visible))
        view.cacheDisplay(in: visible, to: image)
        return Data(bytes: try #require(image.bitmapData), count: image.bytesPerRow * image.pixelsHigh)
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

    func press(_ characters: String, keyCode: UInt16) {
        window.sendEvent(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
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
