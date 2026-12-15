import AppKit
import SwiftUI

struct AgentRowView: View {
    let row: AgentRow
    let issueURL: URL?
    let isSelected: Bool
    let showsFocus: Bool
    let select: () -> Void
    let open: () -> Void
    let copy: () -> Void

    @State private var isHovered = false

    private var session: AgentSession { row.session }

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: row.isChild ? "arrow.turn.down.right" : "terminal")
                .resizable()
                .scaledToFit()
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Spacing.sm) {
                    Text(session.displayName)
                        .foregroundStyle(Color.textPrimary)
                        .layoutPriority(1)
                    if let activity = session.activity {
                        Text(activity)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
                .textStyle(.body)
                .lineLimit(1)
                .truncationMode(.tail)
                subtitle
            }
            Spacer(minLength: Spacing.sm)
            trailing
        }
        .padding(.leading, row.isChild ? Size.icon + Spacing.md : 0)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .background { background }
        .overlay(alignment: .leading) {
            if session.status == .needsMe {
                Rectangle()
                    .fill(Color.warning)
                    .frame(width: Size.focusRing)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: open)
        .simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, select)
        .accessibilityAction(named: "Open issue", open)
        .contextMenu { menu }
    }

    /// The widest version that fits: a folder's name says more than a cut-off
    /// path, and the start time is the first thing to go.
    private var subtitle: some View {
        ViewThatFits(in: .horizontal) {
            subtitle(folder: session.displayFolder, showsStart: true)
            subtitle(folder: session.folderName, showsStart: true)
            subtitle(folder: session.folderName, showsStart: false)
        }
        .foregroundStyle(Color.textSecondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private func subtitle(folder: String?, showsStart: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            if row.showsFolder, let folder {
                Text(verbatim: folder)
                    .textStyle(.code)
                    .help(session.cwd ?? folder)
                dot
            }
            if row.showsBranch, let branch = session.branch {
                Text(verbatim: branch)
                    .textStyle(.code)
                    .help(branch)
                dot
            }
            if showsStart {
                Text("started \(session.startedAt, format: Self.startFormat(session.startedAt))")
                    .textStyle(.caption)
                    .fixedSize()
                    .help(session.startedAt.formatted(date: .abbreviated, time: .standard))
                dot
            }
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                Text("updated \(session.updatedAt, format: .relative(presentation: .named))")
                    .textStyle(.caption)
                    .fixedSize()
            }
            .help("Started \(session.startedAt.formatted(date: .abbreviated, time: .standard)), updated \(session.updatedAt.formatted(date: .abbreviated, time: .standard))")
        }
    }

    private var dot: some View {
        Text(verbatim: "·")
            .textStyle(.caption)
            .accessibilityHidden(true)
    }

    private static func startFormat(_ date: Date) -> Date.FormatStyle {
        Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute()
    }

    private var trailing: some View {
        HStack(spacing: Spacing.sm) {
            if row.showsBranch, let issue = session.issue {
                if let issueURL {
                    IssueLink(id: issue.id, url: issueURL)
                } else {
                    Text(verbatim: issue.id)
                        .textStyle(.code)
                        .foregroundStyle(Color.textSecondary)
                        .help("Add your Linear workspace in Settings to open \(issue.id)")
                }
            }
            statusBadge
        }
        .fixedSize()
    }

    private var statusBadge: Badge {
        switch session.status {
        case .needsMe: Badge(label: session.status.title, variant: .warning, systemImage: "hand.raised")
        case .working: Badge(label: session.status.title, variant: .accent, systemImage: "bolt")
        case .idle: Badge(label: session.status.title, variant: .success, systemImage: "checkmark.circle")
        case .ended: Badge(label: session.status.title, variant: .neutral, systemImage: "stop.circle")
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md)
        ZStack {
            if isSelected {
                shape.fill(Color.accent.opacity(Opacity.tint))
            }
            shape.fill(Color.textPrimary.opacity(isHovered ? Opacity.hover : 0))
            if showsFocus {
                shape.strokeBorder(Color.accent, lineWidth: Size.focusRing)
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if let issue = session.issue {
            Button(issueURL == nil ? "Set Linear Workspace…" : "Open \(issue.id) in Linear", action: open)
        }
        Button("Copy Link or Branch", action: copy)
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(issueURL == nil && session.branch == nil)
        if let branch = session.branch {
            Button("Copy Branch") { Self.copyToPasteboard(branch) }
        }
        Button("Copy Session ID") { Self.copyToPasteboard(session.sessionID) }
        if let cwd = session.cwd {
            Button("Show Folder in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
            }
        }
    }

    private static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private var accessibilityLabel: String {
        [
            session.displayName,
            row.isChild ? "subagent" : nil,
            statusBadge.label,
            session.activity,
            session.folderName.map { "in \($0)" },
            session.branch.map { "on branch \($0)" },
            session.issue.map { "issue \($0.id)" },
            "updated \(session.updatedAt.formatted(.relative(presentation: .named)))",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }
}

/// A link rather than a button: a button inside the focused list would draw
/// the list's focus ring around itself.
private struct IssueLink: View {
    let id: String
    let url: URL
    @State private var isHovered = false

    var body: some View {
        Text(verbatim: id)
            .textStyle(.code, weight: .semibold)
            .foregroundStyle(Color.accent)
            .padding(.horizontal, Spacing.sm)
            .frame(height: Size.badge)
            .background {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.accent.opacity(isHovered ? Opacity.hover : 0))
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture { NSWorkspace.shared.open(url) }
            .help("Open \(id) in Linear (↵)")
            .accessibilityAddTraits(.isLink)
            .accessibilityAction { NSWorkspace.shared.open(url) }
    }
}
