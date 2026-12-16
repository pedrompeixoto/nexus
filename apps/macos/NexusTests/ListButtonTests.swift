import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// SwiftUI only lets a button take focus when keyboard navigation is on in
/// System Settings, so here the button is made focusable to stand in for that.
@MainActor
struct ListButtonTests {
    @Observable final class Probe {
        var focusButton = false
        var listFocusState = false
        var listHasFocus = false
        var presses = 0
        var listKeys = 0
    }

    private struct List: View {
        let probe: Probe
        @State private var listHasFocus = false
        @FocusState private var listFocused: Bool
        @FocusState private var buttonFocused: Bool

        var body: some View {
            ScrollView {
                VStack {
                    Button("Retry") { probe.presses += 1 }
                        .buttonStyle(.nexus(.secondary))
                        .focusable()
                        .focused($buttonFocused)
                        .focusEffectDisabled()
                        .listButton { probe.presses += 1 }
                }
                .padding(Spacing.xl)
                .readsListFocus($listHasFocus)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { _ in
                guard listHasFocus else { return .ignored }
                probe.listKeys += 1
                return .handled
            }
            .onChange(of: probe.focusButton, initial: true) {
                if probe.focusButton { buttonFocused = true } else { listFocused = true }
            }
            .onChange(of: listFocused, initial: true) { probe.listFocusState = listFocused }
            .onChange(of: listHasFocus, initial: true) { probe.listHasFocus = listHasFocus }
        }
    }

    @Test func theRingAndReturnFollowTheButtonsOwnFocus() async throws {
        let probe = Probe()
        let window = NSWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: List(probe: probe))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settle(host)
        #expect(probe.listHasFocus)
        #expect(try accentPixels(in: host) == 0)
        pressReturn(in: window)
        #expect(probe.presses == 0)
        #expect(probe.listKeys == 1)

        probe.focusButton = true
        try await settle(host)
        // Why the ring can't depend on the list's FocusState.
        #expect(probe.listFocusState)
        #expect(!probe.listHasFocus)
        #expect(try accentPixels(in: host) > 100)
        pressReturn(in: window)
        #expect(probe.presses == 1)
        #expect(probe.listKeys == 1)

        probe.focusButton = false
        try await settle(host)
        #expect(probe.listHasFocus)
        #expect(try accentPixels(in: host) == 0)
    }

    private func settle(_ view: NSView) async throws {
        for _ in 0 ..< 20 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func pressReturn(in window: NSWindow) {
        window.sendEvent(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        )!)
    }

    /// The accent is the only purple in the view, and only the ring uses it.
    private func accentPixels(in view: NSView) throws -> Int {
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        var count = 0
        for x in 0 ..< image.pixelsWide {
            for y in 0 ..< image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else { continue }
                if color.blueComponent - color.greenComponent > 0.25 { count += 1 }
            }
        }
        return count
    }
}
