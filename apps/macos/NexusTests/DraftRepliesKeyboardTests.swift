import AppKit
import SwiftUI
import Testing
@testable import Nexus

@MainActor
@Suite(.serialized)
struct DraftRepliesKeyboardTests {
    @Test func editsAndPostsFromTheKeyboard() async throws {
        let harness = try await Harness()
        harness.press("\r", keyCode: 36)
        try await harness.wait { harness.isTyping }
        // Letters type here, also those the list has keys for.
        harness.press("s", keyCode: 1)
        try await harness.wait { harness.findings[0].reply != DraftReplyFixtures.drafts[0].reply }
        #expect(harness.findings[0].reply.count == DraftReplyFixtures.drafts[0].reply.count + 1)
        #expect(harness.findings[0].status == .draft)

        // Held down, ⌘↵ posts only this one.
        let text = harness.findings[0].reply
        harness.press("\r", keyCode: 36, modifiers: .command)
        try await harness.wait { harness.findings[0].status == .posted(FakeReviewComments.url) }
        try await harness.wait { !harness.isTyping }
        for _ in 0 ..< 5 {
            harness.press("\r", keyCode: 36, modifiers: .command, isRepeat: true)
            try await harness.settle()
        }
        #expect(harness.github.posts.map(\.body) == [text])
        #expect(harness.findings[1].status == .draft)

        // Then the list's keys work on the next one.
        harness.press("s", keyCode: 1)
        try await harness.wait { harness.findings[1].status == .skipped }
        harness.press("u", keyCode: 32)
        try await harness.wait { harness.findings[1].status == .draft }
        #expect(harness.github.posts.count == 1)
    }

    @Test func escLeavesTheReplyAndThenTheScreen() async throws {
        let harness = try await Harness()
        harness.press("\r", keyCode: 36)
        try await harness.wait { harness.isTyping }
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { !harness.isTyping }
        #expect(!harness.isClosed)
        // The list has its keys back.
        harness.press("j", keyCode: 38)
        harness.press("s", keyCode: 1)
        try await harness.wait { harness.findings[1].status == .skipped }
        #expect(harness.findings[0].status == .draft)
        harness.press("\u{1B}", keyCode: 53)
        try await harness.wait { harness.isClosed }
    }
}

@MainActor
private final class Harness {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    @Observable final class Closing {
        var isClosed = false
    }

    let github = FakeReviewComments(changes: DraftReplyFixtures.changes())
    private let reviews = DraftReplyFixtures.reviews(DraftReplyFixtures.drafts)
    private let closing = Closing()
    private let window: NSWindow

    init() async throws {
        window = KeyWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: 800, height: 900), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DraftRepliesView(reviews: reviews, id: "p", github: github) { [closing] in closing.isClosed = true })
        window.makeKeyAndOrderFront(nil)
        // The list has focus, and where comments go is known.
        try await wait { self.window.firstResponder !== self.window && self.github.checks > 0 }
        for _ in 0 ..< 10 { try await settle() }
    }

    isolated deinit { window.close() }

    var findings: [ReviewFinding] { reviews["p"]?.findings ?? [] }
    var isTyping: Bool { window.firstResponder is NSText }
    var isClosed: Bool { closing.isClosed }

    func wait(sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(20)
        while !condition() {
            try #require(ContinuousClock.now < end, sourceLocation: sourceLocation)
            try await settle()
        }
    }

    func settle() async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
    }

    /// As the app does it: shortcuts first, then the view with focus. Taken
    /// from the app's queue, so it's the current event.
    func press(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        let key = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isRepeat, keyCode: keyCode
        )!
        NSApp.postEvent(key, atStart: true)
        let event = NSApp.nextEvent(matching: .keyDown, until: .now, inMode: .default, dequeue: true) ?? key
        if modifiers.contains(.command), window.performKeyEquivalent(with: event) { return }
        window.sendEvent(event)
    }
}
