import SwiftUI

struct PaletteCatalog {
    var recent: [PaletteEntry] = []
    var actions: [PaletteEntry] = []
    var screens: [PaletteEntry] = []
    var items: [PaletteEntry] = []
}

final class PaletteRegistry {
    struct Source {
        let id: String
        let screen: SidebarItem?
        let items: () -> [PaletteEntry]
        let actions: () -> [PaletteEntry]
    }

    let recents: RecentItems
    private var sources: [Source] = []

    init(recents: RecentItems = RecentItems()) {
        self.recents = recents
    }

    func register(_ source: Source) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
    }

    func catalog(currentScreen: SidebarItem?, navigate: @escaping (SidebarItem) -> Void) -> PaletteCatalog {
        let items = sources.flatMap { $0.items() }
        let screenActions = currentScreen.map { screen in
            sources.filter { $0.screen == screen }.flatMap { $0.actions() }
        } ?? []
        let globalActions = sources.filter { $0.screen == nil }.flatMap { $0.actions() }
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return PaletteCatalog(
            recent: Array(recents.ids.lazy.compactMap { itemsByID[$0] }.prefix(RecentItems.shown)),
            actions: screenActions + globalActions,
            screens: SidebarItem.allCases.map { .screen($0, navigate: navigate) },
            items: items
        )
    }
}

extension EnvironmentValues {
    @Entry var paletteRegistry: PaletteRegistry?
}

extension View {
    /// The closures run each time the palette opens, so they can read the
    /// view's current model and selection.
    func paletteSource(
        _ id: String,
        screen: SidebarItem? = nil,
        items: @escaping () -> [PaletteEntry] = { [] },
        actions: @escaping () -> [PaletteEntry] = { [] }
    ) -> some View {
        paletteSource(PaletteRegistry.Source(id: id, screen: screen, items: items, actions: actions))
    }

    func paletteSource(_ source: PaletteRegistry.Source) -> some View {
        modifier(PaletteSourceModifier(source: source))
    }
}

private struct PaletteSourceModifier: ViewModifier {
    let source: PaletteRegistry.Source
    @Environment(\.paletteRegistry) private var registry

    func body(content: Content) -> some View {
        content.onAppear { registry?.register(source) }
    }
}
