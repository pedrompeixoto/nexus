import SwiftUI

struct PullRequestRow: View, Equatable {
    let pullRequest: PullRequest
    /// Nil until it loads.
    let status: PullRequestStatus?
    /// How long ago it changed, for VoiceOver. The list gives it, so that a row
    /// is built again when its age changes. The age on screen updates by itself.
    let spokenAge: String
    let isSelected: Bool
    let showsFocus: Bool
    let open: () -> Void
    let copy: () -> Void
    /// The local review, if there is one.
    var review: Review?
    /// The terminal the review would open in.
    var reviewTerminal = TerminalApp.terminal
    var onReview: (ReviewAction) -> Void = { _ in }
    /// The babysitter, if there is one.
    var babysitter: BabysitState?
    /// The terminal the babysitter's session is in.
    var babysitterTerminal = TerminalApp.terminal
    /// Nil where babysitting isn't on offer: only on the user's own pull requests.
    var onBabysit: ((BabysitAction) -> Void)?

    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            PullRequestRowLayout(actionCount: onBabysit == nil ? 1 : 2) {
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
                Color.clear
                    .frame(width: (onBabysit == nil ? 1 : 2) * Size.control, height: Size.badge)
                    .anchorPreference(key: ActionPlace.self, value: .bounds) { isHovered || isSelected ? $0 : nil }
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
            Divider()
            ForEach(ReviewAction.available(for: review), id: \.self) { action in
                Button(action.title(for: review, in: reviewTerminal)) { onReview(action) }
            }
            if let onBabysit {
                Divider()
                ForEach(BabysitAction.available(for: babysitter), id: \.self) { action in
                    Button(action.title(in: babysitterTerminal)) { onBabysit(action) }
                }
            }
        }
        .help(pullRequest.url.absoluteString)
        .overlayPreferenceValue(ActionPlace.self) { place in
            if let place {
                GeometryReader { geometry in
                    let frame = geometry[place]
                    HStack(spacing: 0) {
                        if let onBabysit, let action = BabysitAction.available(for: babysitter).first {
                            actionButton(action.title(in: babysitterTerminal), action.systemImage, action.shortcut) { onBabysit(action) }
                                .frame(width: Size.control)
                        }
                        if let action = ReviewAction.available(for: review).first {
                            actionButton(action.title(for: review, in: reviewTerminal), action.systemImage(for: review), action.shortcut) { onReview(action) }
                                .frame(width: Size.control)
                        }
                    }
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .onHover { isHovered = $0 }
    }

    /// Whether the row looks the same, so it isn't built again when another one
    /// changes. The closures can't be compared, and needn't be: they only
    /// depend on the pull request and on models that outlive the row.
    static func == (a: Self, b: Self) -> Bool {
        a.pullRequest == b.pullRequest && a.status == b.status && a.spokenAge == b.spokenAge
            && a.isSelected == b.isSelected && a.showsFocus == b.showsFocus
            && a.review == b.review && a.reviewTerminal == b.reviewTerminal
            && a.babysitter == b.babysitter && a.babysitterTerminal == b.babysitterTerminal
            && (a.onBabysit == nil) == (b.onBabysit == nil)
    }

    /// Where the row's actions go. They can't be inside the row's own button.
    private struct ActionPlace: PreferenceKey {
        static let defaultValue: Anchor<CGRect>? = nil
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }

    private func actionButton(_ title: String, _ systemImage: String, _ shortcut: String?, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .frame(width: Size.iconSm, height: Size.iconSm)
        }
        .buttonStyle(.nexus(.plain, compact: true))
        .listButton(action: perform)
        .focusable(false)
        .fixedSize()
        .help(shortcut.map { "\(title) (\($0))" } ?? title)
        .accessibilityLabel(title)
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
        return [
            pullRequest.title,
            "\(pullRequest.repository) number \(pullRequest.number)",
            "by \(pullRequest.author)",
            pullRequest.isDraft ? "Draft" : nil,
            Self.reviewBadge(status).spokenLabel,
            Self.checksBadge(status).spokenLabel,
            review.map { "Local review: \(Badge($0).spokenLabel)" },
            babysitter.map { Badge($0).spokenLabel },
            "updated \(spokenAge)",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private var badges: some View {
        Self.badges { iconOnly in
            if pullRequest.isDraft {
                Self.draftBadge(iconOnly: iconOnly)
            }
            Self.reviewBadge(status, iconOnly: iconOnly)
            Self.checksBadge(status, iconOnly: iconOnly)
            if let review {
                let badge = Badge(review, iconOnly: iconOnly)
                badge.help(badge.spokenLabel)
            }
            if let babysitter {
                let badge = Badge(babysitter, iconOnly: iconOnly)
                badge.help(badge.spokenLabel)
            }
        }
    }

    /// Until the status loads, a placeholder that never looks like "No reviews" or "No CI".
    static func reviewBadge(_ status: PullRequestStatus?, iconOnly: Bool = false) -> Badge {
        status.map { badge(for: $0.review, iconOnly: iconOnly) } ?? Badge(
            label: "Review", variant: .placeholder, systemImage: "ellipsis", accessibilityLabel: "Review status loading", iconOnly: iconOnly
        )
    }

    static func checksBadge(_ status: PullRequestStatus?, iconOnly: Bool = false) -> Badge {
        status.map { badge(for: $0.checks, iconOnly: iconOnly) } ?? Badge(
            label: "CI", variant: .placeholder, systemImage: "ellipsis", accessibilityLabel: "CI status loading", iconOnly: iconOnly
        )
    }

    /// With their labels if they fit the width the row's layout gives them,
    /// otherwise only their icons.
    static func badges(@ViewBuilder _ badges: (_ iconOnly: Bool) -> some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) { badges(false) }
                .fixedSize()
            HStack(spacing: Spacing.xs) { badges(true) }
                .fixedSize()
        }
    }

    static func draftBadge(iconOnly: Bool = false) -> Badge {
        Badge(label: "Draft", variant: .neutral, systemImage: "pencil", iconOnly: iconOnly)
    }

    static func badge(for review: ReviewStatus, iconOnly: Bool = false) -> Badge {
        switch review {
        case .approved:
            Badge(label: "Approved", variant: .success, systemImage: "checkmark.circle", iconOnly: iconOnly)
        case .changesRequested:
            Badge(label: "Changes requested", variant: .error, systemImage: "exclamationmark.circle", iconOnly: iconOnly)
        case .reviewRequired:
            Badge(label: "Review required", variant: .warning, systemImage: "eye", iconOnly: iconOnly)
        case .none:
            Badge(label: "No reviews", variant: .neutral, systemImage: "minus.circle", iconOnly: iconOnly)
        }
    }

    static func badge(for checks: CheckStatus, iconOnly: Bool = false) -> Badge {
        switch checks {
        case .passing:
            Badge(label: "CI passing", variant: .success, systemImage: "checkmark", iconOnly: iconOnly)
        case .failing:
            Badge(label: "CI failing", variant: .error, systemImage: "xmark", iconOnly: iconOnly)
        case .pending:
            Badge(label: "CI pending", variant: .warning, systemImage: "clock", iconOnly: iconOnly)
        case .none:
            Badge(label: "No CI", variant: .neutral, systemImage: "minus", iconOnly: iconOnly)
        }
    }
}

/// Takes no height, and the width of the narrowest row with a long title and
/// the widest badges: the title gets `Size.rowTitle`, and the badges show only
/// their icons. A lazy stack doesn't ask its rows how narrow they can get, so
/// without this the list, and the window, could get narrower than a row, and
/// the row would overflow its card.
struct PullRequestRowsMinWidth: View {
    var body: some View {
        PullRequestRowLayout(actionCount: 2) {
            Color.clear.frame(width: Size.icon, height: 0)
            Color.clear.frame(width: Size.rowTitle, height: 0)
            Color.clear.frame(width: 0, height: 0)
            PullRequestRow.badges { iconOnly in
                PullRequestRow.draftBadge(iconOnly: iconOnly)
                ZStack {
                    PullRequestRow.reviewBadge(nil, iconOnly: iconOnly)
                    ForEach(ReviewStatus.allCases, id: \.self) { PullRequestRow.badge(for: $0, iconOnly: iconOnly) }
                }
                ZStack {
                    PullRequestRow.checksBadge(nil, iconOnly: iconOnly)
                    ForEach(CheckStatus.allCases, id: \.self) { PullRequestRow.badge(for: $0, iconOnly: iconOnly) }
                }
                Badge.widestReviewBadges(iconOnly: iconOnly)
                Badge.widestBabysitBadges(iconOnly: iconOnly)
            }
            Color.clear.frame(width: 0, height: 0)
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 0)
        .hidden()
        .accessibilityHidden(true)
    }
}

/// An icon, a title over a subtitle, badges at the trailing edge, and the
/// row's actions in the gap before them.
///
/// Stacks would do, but they measure their children at several widths, and
/// each stack around them multiplies that. With `ViewThatFits` in the subtitle,
/// one row then took 30 ms. This measures each part once, and answers the
/// stacks around it from that.
struct PullRequestRowLayout: Layout {
    struct Cache {
        /// `badges` with their labels, `iconOnlyBadges` without.
        let icon, title, subtitle, badges, iconOnlyBadges: CGSize

        var textHeight: CGFloat { title.height + subtitle.height }
        var height: CGFloat { max(icon.height, textHeight, badges.height, iconOnlyBadges.height) }
    }

    /// Where the text starts and how wide it and the badges are, in a row of
    /// this width.
    struct Placement: Equatable {
        let textX, textWidth, badgesWidth: CGFloat
    }

    var actionCount = 1

    private static func badgesGap(_ actionCount: Int) -> CGFloat {
        Spacing.md + Spacing.sm + Spacing.md + CGFloat(actionCount - 1) * Size.control
    }

    /// The badges keep their labels while the title still gets `Size.rowTitle`,
    /// or all of its width if it's shorter. Otherwise they drop them, so the
    /// title stays readable.
    static func placement(width: CGFloat, cache: Cache, actionCount: Int = 1) -> Placement {
        let badgesGap = badgesGap(actionCount)
        let textX = cache.icon.width + Spacing.md
        let room = width - textX - min(cache.title.width, Size.rowTitle) - badgesGap
        let badgesWidth = cache.badges.width <= room ? cache.badges.width : cache.iconOnlyBadges.width
        return Placement(textX: textX, textWidth: max(0, width - textX - badgesGap - badgesWidth), badgesWidth: badgesWidth)
    }

    func makeCache(subviews: Subviews) -> Cache {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        // No width fits the labels, so the badges show only their icons.
        let iconOnlyBadges = subviews[3].sizeThatFits(ProposedViewSize(width: 0, height: nil))
        return Cache(icon: sizes[0], title: sizes[1], subtitle: sizes[2], badges: sizes[3], iconOnlyBadges: iconOnlyBadges)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let parts = cache.icon.width + Spacing.md + Self.badgesGap(actionCount)
        let minWidth = parts + min(cache.title.width, Size.rowTitle) + cache.iconOnlyBadges.width
        let idealWidth = parts + max(cache.title.width, cache.subtitle.width) + cache.badges.width
        return CGSize(width: max(minWidth, proposal.width ?? idealWidth), height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let placement = Self.placement(width: bounds.width, cache: cache, actionCount: actionCount)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[3].place(
            at: CGPoint(x: bounds.maxX, y: bounds.midY),
            anchor: .trailing,
            proposal: ProposedViewSize(width: placement.badgesWidth, height: nil)
        )

        subviews[4].place(
            at: CGPoint(x: bounds.maxX - placement.badgesWidth - Self.badgesGap(actionCount) / 2, y: bounds.midY), anchor: .center, proposal: .unspecified
        )

        let x = bounds.minX + placement.textX
        let top = bounds.midY - cache.textHeight / 2
        subviews[1].place(at: CGPoint(x: x, y: top), proposal: ProposedViewSize(width: placement.textWidth, height: cache.title.height))
        subviews[2].place(
            at: CGPoint(x: x, y: top + cache.title.height),
            proposal: ProposedViewSize(width: placement.textWidth, height: cache.subtitle.height)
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
