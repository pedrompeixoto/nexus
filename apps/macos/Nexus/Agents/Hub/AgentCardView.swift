import AppKit
import SwiftUI

struct AgentCardView: View {
    let card: AgentCard
    let telemetry: SessionTelemetry?
    let issueURL: URL?
    let selection: String?
    let showsFocus: Bool
    let select: (String) -> Void
    let open: (String) -> Void
    let openIssue: () -> Void

    private var session: AgentSession { card.session }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SelectableLine(isSelected: selection == session.id, showsFocus: showsFocus, label: sessionLabel) {
                header
            } select: {
                select(session.id)
            } open: {
                open(session.id)
            }
            .contextMenu { menu(session) }
            .id(session.id)
            if !card.subagents.isEmpty { subagents }
        }
        .padding(Spacing.sm)
        .background(Color.warning.opacity(card.mood == .needsMe ? Opacity.tint : 0))
        .background(Color.surface)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(card.mood == .idle ? Color.borderStrong : card.mood.color)
                .frame(width: Size.focusRing)
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                AgentCat(mood: card.mood, collar: session.collar)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.displayName)
                        .textStyle(.body, weight: .semibold)
                        .foregroundStyle(Color.textPrimary)
                        .help(session.displayName)
                    AgentMoodText(card: card)
                    place
                }
                .lineLimit(1)
            }
            if let activity = session.activity, card.mood == .needsMe || card.mood == .working {
                Text(activity)
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .help(activity)
            }
            if let telemetry, telemetry.stats.modelCalls > 0 { usage(telemetry) }
        }
    }

    private var place: some View {
        HStack(spacing: Spacing.xs) {
            if let issue = session.issue {
                Text(verbatim: issue.id)
                    .help(issueURL == nil ? "Add your Linear workspace in Settings to open \(issue.id)" : "Open \(issue.id) in Linear with o")
            }
            if let folder = session.folderName {
                Text(verbatim: folder)
                    .truncationMode(.middle)
                    .help([session.cwd, session.branch].compactMap { $0 }.joined(separator: "\n"))
            }
            if let failed = telemetry.map({ $0.stats.toolFailures + $0.stats.modelErrors }), failed > 0 {
                Spacer(minLength: 0)
                Text("\(failed) failed")
                    .textStyle(.caption)
                    .foregroundStyle(Color.error)
                    .fixedSize()
                    .help("Tools and model calls that failed")
            }
        }
        .textStyle(.code)
        .foregroundStyle(Color.textSecondary)
    }

    private func usage(_ telemetry: SessionTelemetry) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                Text("\(AgentFormat.tokens(telemetry.stats.tokens)) tokens")
                Text(AgentFormat.cost(telemetry.stats.cost))
                    .foregroundStyle(Color.textPrimary)
                Spacer(minLength: 0)
                if let context = telemetry.context {
                    Text("\(context.fraction.formatted(.percent.precision(.fractionLength(0)))) context")
                        .help("\(context.tokens.formatted()) of \(context.window.formatted()) tokens at the last model call")
                }
            }
            .textStyle(.caption)
            .foregroundStyle(Color.textSecondary)
            .lineLimit(1)
            if let context = telemetry.context { Meter(fraction: context.fraction) }
        }
    }

    private var subagents: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(card.subagents) { subagent in
                let stats = telemetry?.agents[subagent.id]
                SelectableLine(
                    isSelected: selection == subagent.id, showsFocus: showsFocus,
                    label: [subagent.displayName, "subagent", subagent.mood.title, subagent.activity].compactMap { $0 }.joined(separator: ", ")
                ) {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: subagent.mood.systemImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: Size.iconSm, height: Size.iconSm)
                            .foregroundStyle(subagent.mood.color)
                        Text(subagent.displayName)
                            .foregroundStyle(Color.textPrimary)
                        Spacer(minLength: Spacing.xs)
                        if let stats, stats.modelCalls > 0 {
                            Text("\(AgentFormat.tokens(stats.tokens)) · \(AgentFormat.cost(stats.cost))")
                                .foregroundStyle(Color.textSecondary)
                                .fixedSize()
                        }
                    }
                    .textStyle(.caption)
                    .lineLimit(1)
                    .help([subagent.mood.title, subagent.activity].compactMap { $0 }.joined(separator: ": "))
                } select: {
                    select(subagent.id)
                } open: {
                    open(subagent.id)
                }
                .contextMenu { menu(subagent) }
                .id(subagent.id)
            }
            if card.hiddenSubagents > 0 {
                Text("\(card.hiddenSubagents) more finished")
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, Spacing.xs)
            }
        }
        .padding(.leading, Spacing.sm)
    }

    private var sessionLabel: String {
        [
            session.displayName, card.mood.title, session.activity, session.folderName.map { "in \($0)" },
            session.issue.map { "issue \($0.id)" },
            telemetry.map { "\(AgentFormat.tokens($0.stats.tokens)) tokens, \(AgentFormat.cost($0.stats.cost))" },
        ].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private func menu(_ agent: AgentSession) -> some View {
        Button("Open Transcript") { open(agent.id) }
        if let issue = agent.issue {
            Button(issueURL == nil ? "Set Linear Workspace…" : "Open \(issue.id) in Linear", action: openIssue)
        }
        Divider()
        if let issueURL {
            Button("Copy Link") { PullRequestPalette.copyToPasteboard(issueURL.absoluteString) }
        }
        if let branch = agent.branch {
            Button("Copy Branch") { PullRequestPalette.copyToPasteboard(branch) }
        }
        Button("Copy Session ID") { PullRequestPalette.copyToPasteboard(agent.sessionID) }
        if let cwd = agent.cwd {
            Button("Show Folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd) }
        }
    }
}

/// A tap gesture rather than a button, which would take the keyboard focus
/// from the list around it.
private struct SelectableLine<Content: View>: View {
    let isSelected: Bool
    let showsFocus: Bool
    let label: String
    @ViewBuilder let content: Content
    let select: () -> Void
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        content
            .padding(Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.md)
                if isSelected { shape.fill(Color.accent.opacity(Opacity.tint)) }
                shape.fill(Color.textPrimary.opacity(isHovered ? Opacity.hover : 0))
                if isSelected, showsFocus { shape.strokeBorder(Color.accent, lineWidth: Size.focusRing) }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture(count: 2, perform: open)
            .simultaneousGesture(TapGesture().onEnded(select))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction(.default, select)
            .accessibilityAction(named: "Open transcript", open)
    }
}
