import SwiftUI

struct ViewAction {
    let perform: () -> Void
    func callAsFunction() { perform() }
}

struct NavigateAction {
    let perform: (SidebarItem) -> Void
    func callAsFunction(_ item: SidebarItem) { perform(item) }
}

extension FocusedValues {
    @Entry var navigate: NavigateAction?
    @Entry var refresh: ViewAction?
    @Entry var copyLink: ViewAction?
    @Entry var setUpDotfiles: ViewAction?
}

struct AppCommands: Commands {
    @FocusedValue(\.navigate) private var navigate
    @FocusedValue(\.refresh) private var refresh
    @FocusedValue(\.copyLink) private var copyLink
    @FocusedValue(\.setUpDotfiles) private var setUpDotfiles

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            Button("Command Palette…") { CommandPaletteController.toggleInFrontWindow() }
                .keyboardShortcut("k", modifiers: .command)
            Divider()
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
            Button("Set Up Dotfiles") { setUpDotfiles?() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(setUpDotfiles == nil)
            Divider()
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Link") { copyLink?() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(copyLink == nil)
        }
    }
}
