import SwiftUI

struct PullRequestRow: View {
    let pullRequest: PullRequest
    let isSelected: Bool
    let showsFocus: Bool
    let open: () -> Void
    let copy: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.md) {
                Image(systemName: pullRequest.systemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Size.icon, height: Size.icon)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(pullRequest.title)
                        .textStyle(.body)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    subtitle
                }
                Spacer(minLength: Spacing.sm)
                badges
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(isSelected: isSelected, showsFocus: showsFocus))
        .focusable(false)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Opens the pull request in your browser")
        .contextMenu {
            Button("Open in Browser", action: open)
            Button("Copy Link", action: copy)
                .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        .help(pullRequest.url.absoluteString)
    }

    /// The widest version that fits: the repository's owner goes first, then the author.
    private var subtitle: some View {
        ViewThatFits(in: .horizontal) {
            subtitle(repository: pullRequest.repository, showsAuthor: true)
            subtitle(repository: pullRequest.repositoryName, showsAuthor: true)
            subtitle(repository: pullRequest.repositoryName, showsAuthor: false)
        }
        .foregroundStyle(Color.textSecondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private func subtitle(repository: String, showsAuthor: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            Text(verbatim: "\(repository)#\(pullRequest.number)")
                .textStyle(.code)
            Text(verbatim: "·")
                .textStyle(.caption)
                .accessibilityHidden(true)
            if showsAuthor {
                Text(pullRequest.author)
                    .textStyle(.caption)
                Text(verbatim: "·")
                    .textStyle(.caption)
                    .accessibilityHidden(true)
            }
            TimelineView(.everyMinute) { _ in
                Text("updated \(pullRequest.updatedAt, format: .relative(presentation: .named))")
                    .textStyle(.caption)
            }
            .help(pullRequest.updatedAt.formatted(date: .abbreviated, time: .shortened))
        }
    }

    private var accessibilityLabel: String {
        let updated = pullRequest.updatedAt.formatted(.relative(presentation: .named))
        return [
            pullRequest.title,
            "\(pullRequest.repository) number \(pullRequest.number)",
            "by \(pullRequest.author)",
            pullRequest.isDraft ? "Draft" : nil,
            reviewBadge.label,
            checksBadge.label,
            "updated \(updated)",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private var badges: some View {
        HStack(spacing: Spacing.xs) {
            if pullRequest.isDraft {
                Badge(label: "Draft", variant: .neutral, systemImage: "pencil")
            }
            reviewBadge
            checksBadge
        }
        .fixedSize()
    }

    private var reviewBadge: Badge {
        switch pullRequest.review {
        case .approved:
            Badge(label: "Approved", variant: .success, systemImage: "checkmark.circle")
        case .changesRequested:
            Badge(label: "Changes requested", variant: .error, systemImage: "exclamationmark.circle")
        case .reviewRequired:
            Badge(label: "Review required", variant: .warning, systemImage: "eye")
        case .none:
            Badge(label: "No reviews", variant: .neutral, systemImage: "minus.circle")
        }
    }

    private var checksBadge: Badge {
        switch pullRequest.checks {
        case .passing:
            Badge(label: "CI passing", variant: .success, systemImage: "checkmark")
        case .failing:
            Badge(label: "CI failing", variant: .error, systemImage: "xmark")
        case .pending:
            Badge(label: "CI pending", variant: .warning, systemImage: "clock")
        case .none:
            Badge(label: "No CI", variant: .neutral, systemImage: "minus")
        }
    }
}

/// The focus ring sits just inside the row, since rows reach the edges of
/// their card.
private struct RowButtonStyle: ButtonStyle {
    let isSelected: Bool
    let showsFocus: Bool

    func makeBody(configuration: Configuration) -> some View {
        RowBackground(configuration: configuration, isSelected: isSelected, showsFocus: showsFocus)
    }
}

private struct RowBackground: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let showsFocus: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md)
        let overlay = configuration.isPressed ? Opacity.pressed : (isHovered ? Opacity.hover : 0)
        configuration.label
            .background {
                ZStack {
                    if isSelected {
                        shape.fill(Color.accent.opacity(Opacity.tint))
                    }
                    shape.fill(Color.textPrimary.opacity(overlay))
                    if showsFocus {
                        shape.strokeBorder(Color.accent, lineWidth: Size.focusRing)
                    }
                }
            }
            .onHover { isHovered = $0 }
    }
}
