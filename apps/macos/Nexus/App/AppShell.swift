import SwiftUI

struct AppShell: View {
    @Bindable var navigation: AppNavigation
    let agents: AgentsModel
    let agentConnection: AgentConnection
    let agentPreferences: AgentPreferences
    // Views' models live as long as the window, so switching away and back
    // keeps their data, selection and scroll position.
    @State private var pullRequests: PullRequestsModel

    init(
        navigation: AppNavigation,
        agents: AgentsModel,
        agentConnection: AgentConnection,
        agentPreferences: AgentPreferences,
        pullRequests: PullRequestsModel = PullRequestsModel()
    ) {
        self.navigation = navigation
        self.agents = agents
        self.agentConnection = agentConnection
        self.agentPreferences = agentPreferences
        _pullRequests = State(initialValue: pullRequests)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                ForEach(SidebarItem.allCases) { item in
                    SidebarRow(item: item, needsMe: item == .agents ? agents.needsMeCount : 0)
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
        case .agents:
            AgentsView(model: agents, connection: agentConnection, preferences: agentPreferences)
        }
    }
}

private struct SidebarRow: View {
    let item: SidebarItem
    let needsMe: Int

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Label(item.title, systemImage: item.systemImage)
                .textStyle(.body)
            Spacer(minLength: Spacing.sm)
            if needsMe > 0 {
                Badge(label: "\(needsMe)", variant: .warning, systemImage: "hand.raised", monospaced: true)
                    .accessibilityLabel("\(needsMe) need you")
            }
            if let hint = item.shortcutHint {
                ShortcutHint(hint)
            }
        }
        .help(item.shortcutHint.map { "\(item.title) (\($0))" } ?? item.title)
    }
}
