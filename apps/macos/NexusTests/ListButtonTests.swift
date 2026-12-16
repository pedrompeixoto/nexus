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
            contentRect: CGRect(x: -30000, y: -30000, width: 160, height: 80),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: List(probe: probe))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await wait(for: host) { probe.listHasFocus }
        #expect(try accentPixels(in: host) == 0)
        pressReturn(in: window)
        #expect(probe.presses == 0)
        #expect(probe.listKeys == 1)

        probe.focusButton = true
        try await wait(for: host) { !probe.listHasFocus }
        // Why the ring can't depend on the list's FocusState.
        #expect(probe.listFocusState)
        #expect(try accentPixels(in: host) > 100)
        pressReturn(in: window)
        #expect(probe.presses == 1)
        #expect(probe.listKeys == 1)

        probe.focusButton = false
        try await wait(for: host) { probe.listHasFocus }
        #expect(try accentPixels(in: host) == 0)
    }

    /// Fails after a time no machine should need, so a slow one only waits longer.
    private func wait(for view: NSView, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < end)
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        // Draw what follows from the change.
        view.layoutSubtreeIfNeeded()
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
    /// Reads the bytes of a 1x bitmap: `colorAt` on every pixel takes seconds
    /// on a slow machine, and keeps the main actor from other tests meanwhile.
    private func accentPixels(in view: NSView) throws -> Int {
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(view.bounds.width),
            pixelsHigh: Int(view.bounds.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 32
        ))
        view.cacheDisplay(in: view.bounds, to: image)
        let bytes = UnsafeBufferPointer(start: try #require(image.bitmapData), count: image.bytesPerRow * image.pixelsHigh)
        var count = 0
        for y in 0 ..< image.pixelsHigh {
            for x in 0 ..< image.pixelsWide {
                let red = y * image.bytesPerRow + x * 4
                let (green, blue, alpha) = (Int(bytes[red + 1]), Int(bytes[red + 2]), bytes[red + 3])
                if alpha > 127, blue - green > 64 { count += 1 }
            }
        }
        return count
    }
}
