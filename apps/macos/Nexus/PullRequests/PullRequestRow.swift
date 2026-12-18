import SwiftUI

struct PullRequestRow: View {
    let pullRequest: PullRequest
    /// Nil until it loads.
    let status: PullRequestStatus?
    let isSelected: Bool
    let showsFocus: Bool
    let open: () -> Void
    let copy: () -> Void

    var body: some View {
        Button(action: open) {
            PullRequestRowLayout {
                Image(systemName: pullRequest.systemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Size.icon, height: Size.icon)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
                Text(pullRequest.title)
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                subtitle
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
            reviewBadge.spokenLabel,
            checksBadge.spokenLabel,
            "updated \(updated)",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private var badges: some View {
        HStack(spacing: Spacing.xs) {
            if pullRequest.isDraft {
                Self.draftBadge
            }
            reviewBadge
            checksBadge
        }
        .fixedSize()
    }

    private var reviewBadge: Badge { status.map { Self.badge(for: $0.review) } ?? Self.reviewPlaceholder }
    private var checksBadge: Badge { status.map { Self.badge(for: $0.checks) } ?? Self.checksPlaceholder }

    fileprivate static let draftBadge = Badge(label: "Draft", variant: .neutral, systemImage: "pencil")

    /// Until the status loads. Never looks like "No reviews" or "No CI".
    fileprivate static let reviewPlaceholder = Badge(label: "Review", variant: .placeholder, systemImage: "ellipsis", accessibilityLabel: "Review status loading")
    fileprivate static let checksPlaceholder = Badge(label: "CI", variant: .placeholder, systemImage: "ellipsis", accessibilityLabel: "CI status loading")

    fileprivate static func badge(for review: ReviewStatus) -> Badge {
        switch review {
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

    fileprivate static func badge(for checks: CheckStatus) -> Badge {
        switch checks {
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

/// Takes no height, and the width of the narrowest row with the widest badges.
/// A lazy stack doesn't ask its rows how narrow they can get, so without this
/// the list, and the window, could get narrower than a row, and the row would
/// overflow its card.
struct PullRequestRowsMinWidth: View {
    var body: some View {
        PullRequestRowLayout {
            Color.clear.frame(width: Size.icon, height: 0)
            Color.clear.frame(width: 0, height: 0)
            Color.clear.frame(width: 0, height: 0)
            HStack(spacing: Spacing.xs) {
                PullRequestRow.draftBadge
                ZStack {
                    PullRequestRow.reviewPlaceholder
                    ForEach(ReviewStatus.allCases, id: \.self) { PullRequestRow.badge(for: $0) }
                }
                ZStack {
                    PullRequestRow.checksPlaceholder
                    ForEach(CheckStatus.allCases, id: \.self) { PullRequestRow.badge(for: $0) }
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 0)
        .hidden()
        .accessibilityHidden(true)
    }
}

/// An icon, a title over a subtitle, and badges at the trailing edge.
///
/// Stacks would do, but they measure their children at several widths, and
/// each stack around them multiplies that. With `ViewThatFits` in the subtitle,
/// one row then took 30 ms. This measures each part once, and answers the
/// stacks around it from that.
private struct PullRequestRowLayout: Layout {
    struct Cache {
        let icon, title, subtitle, badges: CGSize

        var textHeight: CGFloat { title.height + subtitle.height }
    }

    private static let badgesGap = Spacing.md + Spacing.sm + Spacing.md

    func makeCache(subviews: Subviews) -> Cache {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return Cache(icon: sizes[0], title: sizes[1], subtitle: sizes[2], badges: sizes[3])
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let minWidth = cache.icon.width + Spacing.md + Self.badgesGap + cache.badges.width
        let idealWidth = minWidth + max(cache.title.width, cache.subtitle.width)
        return CGSize(
            width: max(minWidth, proposal.width ?? idealWidth),
            height: max(cache.icon.height, cache.textHeight, cache.badges.height)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[3].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)

        let x = bounds.minX + cache.icon.width + Spacing.md
        let width = max(0, bounds.maxX - cache.badges.width - Self.badgesGap - x)
        let top = bounds.midY - cache.textHeight / 2
        subviews[1].place(at: CGPoint(x: x, y: top), proposal: ProposedViewSize(width: width, height: cache.title.height))
        subviews[2].place(
            at: CGPoint(x: x, y: top + cache.title.height),
            proposal: ProposedViewSize(width: width, height: cache.subtitle.height)
        )
    }

    // Asking the parts for their alignment would measure them again.
    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }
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
