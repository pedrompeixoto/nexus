import Foundation

enum DotfilesPalette {
    static func source(
        _ model: DotfilesModel,
        copy: @escaping @MainActor (String) -> Void = PullRequestPalette.copyToPasteboard
    ) -> PaletteRegistry.Source {
        PaletteRegistry.Source(id: "dotfiles", screen: .dotfiles, items: { [] }, actions: {
            var actions: [PaletteEntry] = []
            if model.canRun {
                actions.append(.action("dotfiles/set-up", title: "Set Up Dotfiles", systemImage: "play", shortcut: "⌘↵", perform: model.start))
            }
            if !model.log.isEmpty {
                actions.append(.action("dotfiles/copy-output", title: "Copy Output", systemImage: "doc.on.doc") { copy(model.log.text) })
            }
            return actions
        })
    }
}
