import AppKit
import SwiftUI

// The Pull requests view's empty and error states. Each says what happened
// and offers the next action as a button.

/// What to tell the user about a `GitHubError`.
struct GitHubErrorPresentation {
    static let loginCommand = "gh auth login"
    static let installURL = URL(string: "https://cli.github.com")!

    let systemImage: String
    let title: String
    let message: String
    /// Show `gh auth login` and a button to copy it.
    let showsLoginCommand: Bool
    /// Offer to open the GitHub CLI's install page.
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
        case let .api(detail):
            systemImage = "exclamationmark.triangle"
            title = "GitHub returned an error"
            message = detail
            showsLoginCommand = false
            showsInstall = false
        }
    }
}

/// The whole-view state when nothing has loaded yet.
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

/// Shown above the list when a refresh fails but older results are still on
/// screen.
struct GitHubErrorBanner: View {
    let error: GitHubError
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
            RetryButton(variant: .secondary, action: retry)
        }
        .padding(Spacing.lg)
        .background {
            // A standard card: the error icon and the title carry the meaning.
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A quiet line above the list when GitHub left some results out, such as
/// the repos of an organization that enforces SAML. The rows still show.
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

/// Both sections are empty.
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

// MARK: - Building blocks

private struct StateMessage<Detail: View, Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder let detail: Detail
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .textStyle(.title)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            Text(title)
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textStyle(.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            detail
            HStack(spacing: Spacing.sm) {
                actions
            }
            .padding(.top, Spacing.sm)
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A command to type, in monospace, selectable so it can be copied by hand.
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

/// Retry or Refresh, with its ⌘R hint.
private struct RetryButton: View {
    var title = "Retry"
    let variant: NexusButtonStyle.Variant
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                Text(title)
                ShortcutHint("⌘R", onAccent: variant == .primary)
            }
        }
        .buttonStyle(.nexus(variant))
        .help("\(title) (⌘R)")
    }
}

/// Copies text and says so for a moment.
private struct CopyButton: View {
    let text: String
    let label: String
    let variant: NexusButtonStyle.Variant
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.nexus(variant))
    }
}
