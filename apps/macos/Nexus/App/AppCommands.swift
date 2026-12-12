import SwiftUI

/// An action the focused window's current view offers to the menu bar, such
/// as Refresh. Views publish one with `.focusedSceneValue`.
struct ViewAction {
    let perform: () -> Void
    func callAsFunction() { perform() }
}

/// Goes to a sidebar item in the focused window.
struct NavigateAction {
    let perform: (SidebarItem) -> Void
    func callAsFunction(_ item: SidebarItem) { perform(item) }
}

extension FocusedValues {
    /// Go to a sidebar item in the focused window.
    @Entry var navigate: NavigateAction?
    /// Refresh the current view (⌘R).
    @Entry var refresh: ViewAction?
    /// Copy the selected item's link (⇧⌘C).
    @Entry var copyLink: ViewAction?
}

/// Menu bar commands. Each shows its shortcut, so it can be learned there.
struct AppCommands: Commands {
    @FocusedValue(\.navigate) private var navigate
    @FocusedValue(\.refresh) private var refresh
    @FocusedValue(\.copyLink) private var copyLink

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(SidebarItem.allCases) { item in
                if let key = item.shortcutKey {
                    Button(item.title) { navigate?(item) }
                        .keyboardShortcut(key, modifiers: .command)
                        .disabled(navigate == nil)
                } else {
                    Button(item.title) { navigate?(item) }
                        .disabled(navigate == nil)
                }
            }
            Divider()
            Button("Refresh") { refresh?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(refresh == nil)
            Divider()
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Link") { copyLink?() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(copyLink == nil)
        }
    }
}
