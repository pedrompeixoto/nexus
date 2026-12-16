import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// Shows the view in a window off screen, to check what only the scroll view
/// decides: when pages load, and what stays in place.
@MainActor
@Suite(.serialized)
struct PullRequestsScrollTests {
    @Test func aPageLoadsWhenItsRowComesIntoView() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 60))
        let harness = try await Harness(loader)
        try await harness.settle()
        #expect(loader.requestCount(.involved) == 1)

        try await harness.scrollToEnd()
        #expect(harness.model[.involved].rows.count == 49)
        #expect(loader.requestCount(.involved) == 2)

        try await harness.scrollToEnd()
        #expect(harness.model[.involved].rows.count == 60)
        #expect(loader.requestCount(.involved) == 3)
    }

    @Test func shortPagesKeepLoadingUntilTheyFillTheView() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 60), pageSize: 3)
        let harness = try await Harness(loader)
        try await harness.settle(for: .seconds(1))
        let rows = harness.model[.involved].rows.count
        #expect(rows > 8 && rows < 20)
    }

    @Test func aFailedPageWaitsForARetry() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 60))
        let harness = try await Harness(loader)
        loader.fail(.involved, with: GitHubError.unavailable(status: 502))
        try await harness.scrollToEnd()
        try await harness.settle()
        #expect(harness.model[.involved].pageError != nil)
        #expect(harness.model[.involved].rows.count == 25)
        #expect(loader.requestCount(.involved) == 2)
    }

    @Test func refreshKeepsTheRowsInPlace() async throws {
        let all = makePullRequests("i", 60)
        let loader = FakeLoader(involved: all)
        let harness = try await Harness(loader)
        try await harness.scroll(to: 500)
        let height = harness.contentHeight

        // Three come in above the rows on screen, and the selected one closes.
        loader.set(.involved, makePullRequests("new", 3, newest: 20000) + all.dropFirst())
        await harness.model.refresh()
        try await harness.settle()

        #expect(harness.model[.involved].rows.count == 49)
        let row = (harness.contentHeight - height) / CGFloat(49 - 25)
        #expect(abs(harness.offset - (500 + 2 * row)) < 1)
    }

    @Test func refreshAtTheTopShowsTheNewRows() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 20))
        let harness = try await Harness(loader)
        loader.set(.involved, makePullRequests("new", 3, newest: 20000) + makePullRequests("i", 20))
        await harness.model.refresh()
        try await harness.settle()
        #expect(harness.offset == 0)
        #expect(harness.model.selection == "i0")
    }

    @Test func movingDownWithTheKeyboardLoadsThePageAndShowsItsProgress() async throws {
        let loader = FakeLoader(involved: makePullRequests("i", 60))
        let harness = try await Harness(loader)
        loader.hold(.involved)
        for _ in 0 ..< 30 { harness.press("j", keyCode: 38) }
        try await harness.settle()
        #expect(harness.model.selection == "i24")
        #expect(harness.model[.involved].isLoadingPage)
        // The page's row is below the last pull request, so showing it
        // scrolls to within the list's margins of the end.
        #expect(harness.contentHeight - harness.offset - harness.viewportHeight < 2 * Spacing.xxl)

        loader.release(.involved)
        try await harness.settle()
        harness.press("j", keyCode: 38)
        #expect(harness.model.selection == "i25")
    }
}

@MainActor
private final class Harness {
    let model: PullRequestsModel
    private let window: NSWindow
    private let scrollView: NSScrollView

    init(_ loader: FakeLoader) async throws {
        model = PullRequestsModel(loader: loader)
        await model.refresh()
        let window = NSWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PullRequestsView(model: model))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        try await Self.settle(window)
        scrollView = try #require(Self.scrollView(in: window.contentView))
    }

    isolated deinit { window.close() }

    var offset: CGFloat { scrollView.contentView.bounds.minY }
    var viewportHeight: CGFloat { scrollView.contentView.bounds.height }
    var contentHeight: CGFloat { scrollView.documentView?.frame.height ?? 0 }

    func settle(for duration: Duration = .milliseconds(400)) async throws {
        try await Self.settle(window, for: duration)
    }

    func scroll(to offset: CGFloat) async throws {
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        try await settle()
    }

    func scrollToEnd() async throws {
        try await scroll(to: contentHeight - viewportHeight)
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

    private static func settle(_ window: NSWindow, for duration: Duration = .milliseconds(400)) async throws {
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scrollView = view as? NSScrollView { return scrollView }
        return view.subviews.lazy.compactMap { Self.scrollView(in: $0) }.first
    }
}
