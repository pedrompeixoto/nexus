import AppKit
import SwiftUI

extension Badge {
    /// The state of a pull request's local review.
    init(_ review: Review, iconOnly: Bool = false) {
        let (label, variant, systemImage): (String, Variant, String) = switch review.status {
        case .reviewing where review.needsUser == true: ("Needs me", .warning, "hand.raised")
        case .preparing, .reviewing: ("Reviewing", .neutral, "hourglass")
        case .ready: ("Review ready", .success, "checkmark.seal")
        case .failed: ("Review failed", .error, "exclamationmark.triangle")
        }
        self.init(
            label: label, variant: variant, systemImage: systemImage,
            accessibilityLabel: review.problem.map { "\(label): \($0.title())" }, iconOnly: iconOnly
        )
    }

    static func widestReviewBadges(iconOnly: Bool) -> some View {
        ZStack {
            ForEach(["hourglass", "hand.raised", "checkmark.seal", "exclamationmark.triangle"], id: \.self) { image in
                Badge(label: "Review failed", systemImage: image, iconOnly: iconOnly)
            }
        }
    }
}

/// Why a review failed, with what fixes it.
struct ReviewNoticeBanner: View {
    let notice: ReviewsModel.Notice
    /// The fixes on offer, the best one first. Empty if the pull request left the list.
    let actions: [ReviewAction]
    let review: Review?
    let terminal: TerminalApp
    let perform: (ReviewAction) -> Void
    let dismiss: () -> Void

    var body: some View {
        AgentProblemBanner(
            title: notice.problem.title(), repository: notice.repository, number: notice.number,
            message: notice.problem.message(repository: notice.repository),
            needsClaude: notice.problem.fix == .installClaude,
            fixes: actions.filter { $0 != .remove }.map { action in
                .init(title: title(action), systemImage: action.systemImage(for: review)) { perform(action) }
            },
            dismiss: dismiss
        )
    }

    private func title(_ action: ReviewAction) -> String {
        switch action {
        case .chooseFolder: "Choose folder…"
        case .openSession: "Open in \((review?.openTerminal ?? terminal).name)"
        default: "Retry"
        }
    }
}

/// Why an agent couldn't do its job for a pull request, with what fixes it.
struct AgentProblemBanner: View {
    struct Fix {
        let title: String
        let systemImage: String
        let perform: () -> Void
    }

    let title: String
    let repository: String
    let number: Int
    let message: String
    /// Claude Code isn't installed, so that comes first.
    let needsClaude: Bool
    /// The best one first.
    let fixes: [Fix]
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.error)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("\(title) · \(repository)#\(String(number))")
                        .textStyle(.body, weight: .semibold)
                        .foregroundStyle(Color.textPrimary)
                    Text(message)
                        .textStyle(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if needsClaude { CodeBlock(text: ReviewProblem.installCommand) }
                HStack(spacing: Spacing.sm) {
                    if needsClaude {
                        CopyButton(text: ReviewProblem.installCommand, label: "Copy command", variant: .primary)
                        Button("Installation guide") { NSWorkspace.shared.open(ReviewProblem.installURL) }
                            .buttonStyle(.nexus(.secondary))
                    }
                    ForEach(Array(fixes.prefix(needsClaude ? 1 : 2).enumerated()), id: \.offset) { index, fix in
                        Button(action: fix.perform) {
                            Label(fix.title, systemImage: fix.systemImage)
                        }
                        .buttonStyle(.nexus(index == 0 && !needsClaude ? .primary : .secondary))
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: Size.icon, height: Size.icon)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.textSecondary)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        // Text that wraps at no width at all would make the window very tall.
        .frame(minWidth: Size.rowTitle)
        .padding(Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .contain)
    }
}
