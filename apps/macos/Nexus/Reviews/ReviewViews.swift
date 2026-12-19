import AppKit
import SwiftUI

extension Badge {
    /// The state of a pull request's local review.
    init(_ review: Review, iconOnly: Bool = false) {
        let (label, variant, systemImage): (String, Variant, String) = switch review.status {
        case .preparing, .reviewing: ("Reviewing", .neutral, "hourglass")
        case .ready: ("Review ready", .success, "checkmark.seal")
        case .failed: ("Review failed", .error, "exclamationmark.triangle")
        }
        self.init(
            label: label, variant: variant, systemImage: systemImage,
            accessibilityLabel: review.problem.map { "\(label): \($0.title)" }, iconOnly: iconOnly
        )
    }

    static func widestReviewBadges(iconOnly: Bool) -> some View {
        ZStack {
            ForEach(["hourglass", "checkmark.seal", "exclamationmark.triangle"], id: \.self) { image in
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
    let perform: (ReviewAction) -> Void
    let dismiss: () -> Void

    private var needsClaude: Bool { notice.problem.fix == .installClaude }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.error)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("\(notice.problem.title) \(Text("\(notice.repository)#\(notice.number)".codeSafe).foregroundStyle(Color.textSecondary))")
                        .textStyle(.body, weight: .semibold)
                        .foregroundStyle(Color.textPrimary)
                    Text(notice.problem.message(repository: notice.repository))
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
                    ForEach(Array(buttons.enumerated()), id: \.element) { index, action in
                        Button { perform(action) } label: {
                            Label(Self.title(action), systemImage: action.systemImage(for: review))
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
        .padding(Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .contain)
    }

    private var buttons: [ReviewAction] { actions.filter { $0 != .remove }.prefix(needsClaude ? 1 : 2).map(\.self) }

    private static func title(_ action: ReviewAction) -> String {
        switch action {
        case .chooseFolder: "Choose folder…"
        case .openSession: "Open in Terminal"
        default: "Retry"
        }
    }
}

private extension String {
    /// Keeps `owner/repo#1` on one line.
    var codeSafe: String { replacingOccurrences(of: "-", with: "\u{2011}") }
}
