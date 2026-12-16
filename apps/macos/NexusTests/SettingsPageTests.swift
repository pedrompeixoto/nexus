import AppKit
import SwiftUI
import Testing
@testable import Nexus

@MainActor
struct SettingsPageTests {
    let screen = CGRect(x: 0, y: 60, width: 1512, height: 889)

    @Test func aWindowOnTheScreenStaysWhereItIs() {
        let window = CGRect(x: 100, y: 200, width: 560, height: 600)
        #expect(SettingsWindow.origin(of: window, in: screen) == window.origin)
    }

    @Test func aWindowPastTheBottomMovesUp() {
        let window = CGRect(x: 100, y: -40, width: 560, height: 800)
        #expect(SettingsWindow.origin(of: window, in: screen) == CGPoint(x: 100, y: 60))
    }

    @Test func aWindowTallerThanTheScreenKeepsItsTitleBarOnIt() {
        let window = CGRect(x: 100, y: -100, width: 560, height: 1000)
        let origin = SettingsWindow.origin(of: window, in: screen)
        #expect(origin.y + window.height == screen.maxY)
    }

    @Test(arguments: [(CGFloat(500), CGFloat(300)), (200, 200)])
    func contentIsNeverSquashedAndStopsAtTheMaximum(maxHeight: CGFloat, expected: CGFloat) {
        let view = HeightCap(maxHeight: maxHeight) {
            ScrollView { Color.clear.frame(width: 100, height: 300) }
        }
        let host = NSHostingView(rootView: view)
        #expect(host.fittingSize.height == expected)
        // What a window that sizes to its content may shrink to.
        #expect(NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 100, height: 10)).height == expected)
    }
}
