import SwiftUI

/// The window: a sidebar of views and the selected view.
struct AppShell: View {
    @State private var navigation = AppNavigation()
    // Views' models live as long as the window, so switching away and back
    // keeps their data, selection and scroll position.
    @State private var pullRequests: PullRequestsModel

    init(pullRequests: PullRequestsModel = PullRequestsModel()) {
        _pullRequests = State(initialValue: pullRequests)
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
