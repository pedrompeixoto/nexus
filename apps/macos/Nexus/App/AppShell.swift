import SwiftUI

struct AppShell: View {
    @Bindable var navigation: AppNavigation
    let agents: AgentsModel
    let agentConnection: AgentConnection
    let agentTelemetry: AgentTelemetry
    let agentPreferences: AgentPreferences
    // Views' models live as long as the window, so switching away and back
    // keeps their data, selection and scroll position.
    @State private var pullRequests: PullRequestsModel
    let reviews: ReviewsModel
    let babysitters: BabysitterModel
    let dotfiles: DotfilesModel
    @State private var agentsScreen: AgentsScreen
    @State private var palette: PaletteRegistry

    init(
        navigation: AppNavigation,
        pullRequests: PullRequestsModel = PullRequestsModel(),
        reviews: ReviewsModel,
        babysitters: BabysitterModel,
        dotfiles: DotfilesModel,
        agents: AgentsModel,
        agentConnection: AgentConnection,
        agentTelemetry: AgentTelemetry,
        agentPreferences: AgentPreferences,
        agentsScreen: AgentsScreen = AgentsScreen(),
        palette: PaletteRegistry = PaletteRegistry()
    ) {
        self.navigation = navigation
        self.agents = agents
        self.agentConnection = agentConnection
        self.agentTelemetry = agentTelemetry
        _agentsScreen = State(initialValue: agentsScreen)
        self.agentPreferences = agentPreferences
        _pullRequests = State(initialValue: pullRequests)
        self.reviews = reviews
        self.babysitters = babysitters
        self.dotfiles = dotfiles
        _palette = State(initialValue: palette)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                ForEach(SidebarItem.allCases) { item in
                    SidebarRow(item: item, needsMe: item == .agents ? agents.needsMeCount : 0)
                        .tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: Size.sidebar, ideal: Size.sidebar)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.background)
        }
        .focusedSceneValue(\.navigate, NavigateAction { navigation.selection = $0 })
        .appPaletteActions()
        .paletteSource(PullRequestPalette.itemSource(pullRequests, recents: palette.recents))
        .paletteSource(AgentPalette.itemSource(agents, preferences: agentPreferences, recents: palette.recents) { key in
            navigation.selection = .agents
            agents.selection = key
            agentsScreen.page = .transcript
        })
        .commandPalette(palette, selection: $navigation.selection)
    }

    @ViewBuilder private var detail: some View {
        switch navigation.selection {
        case .pullRequests, nil:
            if let id = navigation.draftReplies, reviews[id]?.status == .ready {
                DraftRepliesView(reviews: reviews, id: id) { navigation.draftReplies = nil }
                    .id(id)
            } else {
                PullRequestsView(model: pullRequests, reviews: reviews, babysitters: babysitters) { navigation.draftReplies = $0 }
            }
        case .dotfiles:
            DotfilesView(model: dotfiles)
        case .agents:
            AgentsView(model: agents, telemetry: agentTelemetry, screen: agentsScreen, connection: agentConnection, preferences: agentPreferences)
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
