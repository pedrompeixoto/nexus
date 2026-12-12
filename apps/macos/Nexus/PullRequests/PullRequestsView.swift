import AppKit
import SwiftUI

struct PullRequestsView: View {
    let model: PullRequestsModel

    @Environment(\.paletteRegistry) private var palette
    @FocusState private var listFocused: Bool
    @State private var keys = ListKeys()
    @State private var copiedLink = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Color.border)
                .frame(height: Size.border)
            content
        }
        .task { await model.loadIfNeeded() }
        .focusedSceneValue(\.refresh, ViewAction(perform: refresh))
        .focusedSceneValue(\.copyLink, model.selectedPullRequest.map { pr in ViewAction { copyLink(pr) } })
        .paletteSource(
            "pullRequests",
            screen: .pullRequests,
            items: { PullRequestPalette.items(model.rows, open: open, copyLink: copyLink) },
            actions: {
                PullRequestPalette.actions(selected: model.selectedPullRequest, refresh: refresh, open: open, copyLink: copyLink)
            }
        )
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            Text("Pull requests")
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if model.isLoading, model.sections != nil {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Refreshing")
            }
            Spacer(minLength: Spacing.md)
            status
            Button(action: refresh) {
                HStack(spacing: Spacing.xs) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                    ShortcutHint("⌘R")
                }
            }
            .buttonStyle(.nexus(.secondary))
            .disabled(model.isLoading)
            .help("Refresh (⌘R)")
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    @ViewBuilder private var status: some View {
        Group {
            if copiedLink {
                Text("Link copied")
            } else if let lastUpdated = model.lastUpdated {
                TimelineView(.everyMinute) { _ in
                    Text("Updated \(lastUpdated, format: .relative(presentation: .named))")
                }
            }
        }
        .textStyle(.caption)
        .foregroundStyle(Color.textSecondary)
    }

    @ViewBuilder private var content: some View {
        if let sections = model.sections {
            VStack(spacing: 0) {
                if let error = model.error {
                    GitHubErrorBanner(error: error, retry: refresh)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.top, Spacing.lg)
                }
                if let message = model.partialErrors.first {
                    PartialResultsNotice(message: message)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.top, Spacing.lg)
                }
                if sections.isEmpty {
                    EmptyPullRequestsState(refresh: refresh)
                } else {
                    list(sections)
                }
            }
        } else if let error = model.error {
            GitHubErrorState(error: error, retry: refresh)
        } else {
            VStack(spacing: Spacing.md) {
                ProgressView()
                Text("Loading pull requests…")
                    .textStyle(.body)
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ sections: PullRequestSections) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    section("Mine", empty: "You have no open pull requests.", sections.mine)
                    section("Involved", empty: "No open pull requests by other people involve you.", sections.involved)
                }
                .padding(Spacing.xxl)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down, action: handleKey)
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onAppear { listFocused = true }
        }
    }

    private func section(_ title: String, empty: String, _ pullRequests: [PullRequest]) -> some View {
        PullRequestSection(
            title: title,
            emptyText: empty,
            pullRequests: pullRequests,
            selection: model.selection,
            listFocused: listFocused,
            onOpen: { pr in
                model.selection = pr.id
                listFocused = true
                open(pr)
            },
            onCopy: copyLink
        )
    }

    private func refresh() {
        Task { await model.refresh() }
    }

    private func open(_ pr: PullRequest) {
        palette?.recents.add(pr.paletteID)
        NSWorkspace.shared.open(pr.url)
    }

    private func copyLink(_ pr: PullRequest) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pr.url.absoluteString, forType: .string)
        copiedLink = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedLink = false
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        let key: ListKeys.Key = switch press.key {
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .returnKey
        default: .character(press.characters)
        }
        switch keys.handle(key) {
        case .unhandled:
            return .ignored
        case .pending:
            return .handled
        case let .command(command):
            perform(command)
            return .handled
        }
    }

    private func perform(_ command: ListCommand) {
        switch command {
        case .up: model.moveSelection(by: -1)
        case .down: model.moveSelection(by: 1)
        case .first: model.selectFirst()
        case .last: model.selectLast()
        case .open: model.selectedPullRequest.map(open)
        case .copy: model.selectedPullRequest.map(copyLink)
        }
    }
}

private struct PullRequestSection: View {
    let title: String
    let emptyText: String
    let pullRequests: [PullRequest]
    let selection: PullRequest.ID?
    let listFocused: Bool
    let onOpen: (PullRequest) -> Void
    let onCopy: (PullRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text(title)
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                Badge(label: "\(pullRequests.count)", monospaced: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if pullRequests.isEmpty {
                    Text(emptyText)
                        .textStyle(.body)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
                } else {
                    ForEach(Array(pullRequests.enumerated()), id: \.element.id) { index, pr in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.border)
                                .frame(height: Size.border)
                                .padding(.leading, Spacing.md + Size.icon + Spacing.md)
                        }
                        PullRequestRow(
                            pullRequest: pr,
                            isSelected: pr.id == selection,
                            showsFocus: listFocused && pr.id == selection,
                            open: { onOpen(pr) },
                            copy: { onCopy(pr) }
                        )
                        .id(pr.id)
                    }
                }
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
        }
    }
}
