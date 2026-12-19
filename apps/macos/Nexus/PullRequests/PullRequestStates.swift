import AppKit
import SwiftUI

struct GitHubErrorPresentation {
    static let loginCommand = "gh auth login"
    static let installURL = URL(string: "https://cli.github.com")!

    let systemImage: String
    let title: String
    let message: String
    let showsLoginCommand: Bool
    let showsInstall: Bool

    init(_ error: GitHubError) {
        switch error {
        case .ghNotInstalled:
            systemImage = "person.crop.circle.badge.exclamationmark"
            title = "GitHub isn't connected"
            message = "Nexus signs in with the GitHub CLI, but couldn't find gh. Install it, run this in Terminal, then retry."
            showsLoginCommand = true
            showsInstall = true
        case .notLoggedIn:
            systemImage = "person.crop.circle.badge.exclamationmark"
            title = "GitHub isn't connected"
            message = "Nexus signs in with the GitHub CLI, and gh isn't logged in to GitHub. Run this in Terminal, then retry."
            showsLoginCommand = true
            showsInstall = false
        case .ghTimedOut:
            systemImage = "clock.badge.exclamationmark"
            title = "The GitHub CLI didn't respond"
            message = "gh auth token didn't answer within 10 seconds. If gh is waiting for a keychain prompt, answer it, then retry."
            showsLoginCommand = false
            showsInstall = false
        case let .network(detail):
            systemImage = "wifi.exclamationmark"
            title = "Can't reach GitHub"
            message = "Check your connection, then retry. \(detail)"
            showsLoginCommand = false
            showsInstall = false
        case let .unavailable(status):
            systemImage = "exclamationmark.triangle"
            title = "GitHub didn't answer in time"
            message = "GitHub returned HTTP \(status). It may be busy or having problems. Wait a moment, then retry."
            showsLoginCommand = false
            showsInstall = false
        case let .api(detail):
            systemImage = "exclamationmark.triangle"
            title = "GitHub returned an error"
            message = detail
            showsLoginCommand = false
            showsInstall = false
        }
    }
}

struct GitHubErrorState: View {
    let error: GitHubError
    let retry: () -> Void

    var body: some View {
        let presentation = GitHubErrorPresentation(error)
        StateMessage(systemImage: presentation.systemImage, title: presentation.title, message: presentation.message) {
            if presentation.showsLoginCommand {
                CommandChip(text: GitHubErrorPresentation.loginCommand)
            }
        } actions: {
            if presentation.showsInstall {
                Button("Get GitHub CLI") { NSWorkspace.shared.open(GitHubErrorPresentation.installURL) }
                    .buttonStyle(.nexus(.primary))
                CopyButton(text: GitHubErrorPresentation.loginCommand, label: "Copy command", variant: .secondary)
                RetryButton(variant: .secondary, action: retry)
            } else if presentation.showsLoginCommand {
                CopyButton(text: GitHubErrorPresentation.loginCommand, label: "Copy command", variant: .primary)
                RetryButton(variant: .secondary, action: retry)
            } else {
                RetryButton(variant: .primary, action: retry)
            }
        }
    }
}

struct GitHubErrorBanner: View {
    let error: GitHubError
    let retry: () -> Void

    var body: some View {
        GitHubErrorSummary(error: error, retryShortcut: "⌘R", retry: retry)
            .padding(Spacing.lg)
            .background {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .fill(Color.surface)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
    }
}

private struct GitHubErrorSummary: View {
    let error: GitHubError
    /// Only when the shortcut does the same as the button.
    var retryShortcut: String?
    let retry: () -> Void

    var body: some View {
        let presentation = GitHubErrorPresentation(error)
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: presentation.systemImage)
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.error)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(presentation.title)
                    .textStyle(.body, weight: .semibold)
                    .foregroundStyle(Color.textPrimary)
                Text(presentation.message)
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: Spacing.md)
            if presentation.showsLoginCommand {
                CopyButton(text: GitHubErrorPresentation.loginCommand, label: "Copy gh auth login", variant: .secondary)
            }
            RetryButton(shortcut: retryShortcut, variant: .secondary, action: retry)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The last row of a section with more to load: progress, or why the page
/// failed. Coming into view loads the page.
struct PullRequestPageRow: View {
    let state: PullRequestsModel.SectionState
    let load: () -> Void

    @State private var isVisible = false

    var body: some View {
        content
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
            .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
            .onChange(of: isVisible && !state.isRefreshing && !state.isLoadingPage && state.pageError == nil) { _, shouldLoad in
                if shouldLoad { load() }
            }
    }

    @ViewBuilder private var content: some View {
        if let error = state.pageError {
            GitHubErrorSummary(error: error, retry: load)
                .disabled(state.isRefreshing)
        } else {
            HStack(spacing: Spacing.md) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: Size.icon, height: Size.icon)
                Text(state.list == nil ? "Loading pull requests…" : "Loading more pull requests…")
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct PartialResultsNotice: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            Text("Some repos couldn't be searched: \(message)")
                .foregroundStyle(Color.textSecondary)
                .lineLimit(2)
                .help(message)
        }
        .textStyle(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct EmptyPullRequestsState: View {
    static let pullsURL = URL(string: "https://github.com/pulls")!
    let refresh: () -> Void

    var body: some View {
        StateMessage(
            systemImage: "checkmark.circle",
            title: "No open pull requests",
            message: "You have no open pull requests, and none by other people involve you."
        ) {
            EmptyView()
        } actions: {
            RetryButton(title: "Refresh", variant: .secondary, action: refresh)
            Button("Open GitHub") { NSWorkspace.shared.open(Self.pullsURL) }
                .buttonStyle(.nexus(.secondary))
        }
    }
}

private struct CommandChip: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .textStyle(.code)
            .foregroundStyle(Color.textPrimary)
            .textSelection(.enabled)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .background {
                RoundedRectangle(cornerRadius: Radius.sm)
                    .fill(Color.surface)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
    }
}

private struct RetryButton: View {
    var title = "Retry"
    var shortcut: String? = "⌘R"
    let variant: NexusButtonStyle.Variant
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                Text(title)
                if let shortcut { ShortcutHint(shortcut, onAccent: variant == .primary) }
            }
        }
        .buttonStyle(.nexus(variant))
        .listButton(action: action)
        .help(shortcut.map { "\(title) (\($0))" } ?? title)
    }
}

private struct CopyButton: View {
    let text: String
    let label: String
    let variant: NexusButtonStyle.Variant
    @State private var copied = false

    var body: some View {
        Button(action: copy) {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.nexus(variant))
        .listButton(action: copy)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

struct NoMatchingPullRequestsState: View {
    let query: PullRequestQuery
    let filters: PullRequestFilters
    let clearSearch: () -> Void
    let clearFilters: () -> Void

    var body: some View {
        StateMessage(
            systemImage: query.isActive ? "magnifyingglass" : "line.3.horizontal.decrease",
            title: "No matching pull requests",
            message: "None of your pull requests match \(criteria.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
        ) {
            EmptyView()
        } actions: {
            if query.isActive {
                button("Clear search", shortcut: "esc", variant: .primary, action: clearSearch)
            }
            if filters.isActive {
                button("Clear filters", shortcut: "F", variant: query.isActive ? .secondary : .primary, action: clearFilters)
            }
        }
    }

    private var criteria: [String] {
        (query.isActive ? ["“\(query.text.trimmingCharacters(in: .whitespaces))”"] : [])
            + filters.activeGroups.map(filters.summary(of:))
    }

    private func button(
        _ title: String, shortcut: String, variant: NexusButtonStyle.Variant, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                Text(title)
                ShortcutHint(shortcut, onAccent: variant == .primary)
            }
        }
        .buttonStyle(.nexus(variant))
        .listButton(action: action)
    }
}
