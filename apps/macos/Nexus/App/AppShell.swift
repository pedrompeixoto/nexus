import SwiftUI

struct AppShell: View {
    @State private var navigation = AppNavigation()
    // Views' models live as long as the window, so switching away and back
    // keeps their data, selection and scroll position.
    @State private var pullRequests: PullRequestsModel
    @State private var palette: PaletteRegistry

    init(pullRequests: PullRequestsModel = PullRequestsModel(), palette: PaletteRegistry = PaletteRegistry()) {
        _pullRequests = State(initialValue: pullRequests)
        _palette = State(initialValue: palette)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                ForEach(SidebarItem.allCases) { item in
                    SidebarRow(item: item)
                        .tag(item)
                }
            }
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.background)
        }
        .focusedSceneValue(\.navigate, NavigateAction { navigation.selection = $0 })
        .appPaletteActions()
        .paletteSource(PullRequestPalette.itemSource(pullRequests, recents: palette.recents))
        .commandPalette(palette, selection: $navigation.selection)
    }

    @ViewBuilder private var detail: some View {
        switch navigation.selection {
        case .pullRequests, nil:
            PullRequestsView(model: pullRequests)
        }
    }
}

private struct SidebarRow: View {
    let item: SidebarItem

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Label(item.title, systemImage: item.systemImage)
                .textStyle(.body)
            Spacer(minLength: Spacing.sm)
            if let hint = item.shortcutHint {
                ShortcutHint(hint)
            }
        }
        .help(item.shortcutHint.map { "\(item.title) (\($0))" } ?? item.title)
    }
}
