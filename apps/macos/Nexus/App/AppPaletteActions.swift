import AppKit
import SwiftUI

extension View {
    func appPaletteActions() -> some View {
        modifier(AppPaletteActions())
    }
}

private struct AppPaletteActions: ViewModifier {
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.paletteSource("app", actions: {
            [
                .action("app/settings", title: "Settings", systemImage: "gearshape", shortcut: "⌘,") {
                    openSettings()
                },
                .action("app/toggle-sidebar", title: "Toggle Sidebar", systemImage: "sidebar.left", shortcut: "⌃⌘S") {
                    NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
                },
            ]
        })
    }
}
