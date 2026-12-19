import AppKit
import SwiftUI

struct DraftRepliesView: View {
    let close: () -> Void

    @State private var model: DraftRepliesModel
    @State private var keys = ListKeys()
    @State private var listHasFocus = false
    @FocusState private var listFocused: Bool
    @FocusState private var editing: ReviewFinding.ID?

    init(reviews: ReviewsModel, id: PullRequest.ID, github: any ReviewCommenting = GitHubReviewComments(), close: @escaping () -> Void) {
        self.close = close
        _model = State(initialValue: DraftRepliesModel(reviews: reviews, id: id, github: github))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Color.border)
                .frame(height: Size.border)
            VStack(spacing: 0) {
                notices
                if model.findings.isEmpty {
                    StateMessage(
                        systemImage: "checkmark.seal", title: "No findings",
                        message: "The review of \(reference) found nothing to raise."
                    ) {
                        EmptyView()
                    } actions: {
                        Button("Back to pull requests", action: close)
                            .buttonStyle(.nexus(.primary))
                            .listButton(action: close)
                    }
                } else {
                    list
                }
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat], action: handleKey)
            .onAppear {
                model.prepare()
                listFocused = true
            }
        }
        .task { await model.load() }
        .focusedSceneValue(\.refresh, ViewAction(perform: reload))
        .paletteSource("pullRequests", screen: .pullRequests, actions: { paletteActions })
    }

    private var reference: String {
        model.review.map { "\($0.target.repository)#\($0.target.number)" } ?? ""
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Spacing.md) {
            Button(action: close) {
                Image(systemName: "chevron.left")
                    .frame(width: Size.icon, height: Size.icon)
            }
            .buttonStyle(.nexus(.secondary))
            .help("Back to pull requests (esc)")
            .accessibilityLabel("Back to pull requests")
            VStack(alignment: .leading, spacing: 0) {
                Text("Draft replies")
                    .textStyle(.title)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Spacing.sm) {
                    Text(reference)
                        .textStyle(.code)
                        .truncationMode(.middle)
                    Text(progress)
                        .textStyle(.caption)
                        .layoutPriority(1)
                }
                .foregroundStyle(Color.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: Spacing.md)
            if model.review?.canOpenSession == true {
                Button(action: model.openSession) {
                    HStack(spacing: Spacing.xs) {
                        Label("Open in \(model.terminal.name)", systemImage: "terminal")
                        ShortcutHint("t")
                    }
                }
                .buttonStyle(.nexus(.secondary))
                .help("Open Review in \(model.terminal.name) (t)")
                .fixedSize()
            }
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    private var progress: String {
        let total = model.findings.count
        guard total > 0 else { return "No findings" }
        let left = model.findings.count { $0.status == .draft }
        return left == 0 ? "All done" : "\(left) of \(total) left"
    }

    @ViewBuilder private var notices: some View {
        if let error = model.error {
            GitHubErrorBanner(error: error, retry: reload)
                .padding(.horizontal, Spacing.xxl)
                .padding(.top, Spacing.lg)
        }
        if model.hasNewCommits {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Color.warning)
                    .accessibilityHidden(true)
                Text("The pull request has new commits since this review. Check that a finding still applies before you post it.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textStyle(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.lg)
        }
    }

    // MARK: - Findings

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Spacing.md) {
                    ForEach(model.findings) { finding in
                        FindingCard(
                            finding: finding,
                            place: model.place(for: finding),
                            isSelected: finding.id == model.selection,
                            reply: Binding { finding.reply } set: { model.edit(finding.id, reply: $0) },
                            editing: $editing,
                            leave: leaveEditor,
                            post: { act(on: finding, model.post) },
                            postOnPullRequest: { act(on: finding, model.postOnPullRequest) },
                            toggleSkipped: { act(on: finding, model.toggleSkipped) }
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.selection = finding.id
                            leaveEditor()
                        }
                        .id(finding.id)
                    }
                }
                .padding(Spacing.xxl)
                .readsListFocus($listHasFocus)
            }
            .onChange(of: model.selection) { _, selection in
                if let selection { proxy.scrollTo(selection) }
            }
            .onChange(of: editing) { _, id in
                if let id { model.selection = id }
            }
        }
    }

    /// Then the list's keys work on the next one.
    private func act(on finding: ReviewFinding, _ action: (ReviewFinding.ID) -> Void) {
        action(finding.id)
        leaveEditor()
    }

    private func leaveEditor() {
        editing = nil
        listFocused = true
        // A post or a skip removes the editor, and its focus goes with it.
        Task { if editing == nil { listFocused = true } }
    }

    private func reload() {
        Task { await model.load() }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard editing == nil, press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        // Only moving goes on while a key is held down.
        if press.phase == .repeat { return handleListKey(press) }
        switch (press.key, press.characters) {
        case (.escape, _), (_, "h"): close()
        case (_, "s"): model.selected.map { model.toggleSkipped($0.id) }
        case (_, "t"): model.openSession()
        case (_, "u"): model.undoSkip()
        default: return handleListKey(press)
        }
        return .handled
    }

    private func handleListKey(_ press: KeyPress) -> KeyPress.Result {
        // Then a button in the list has focus, and ↵ is for that.
        if press.key == .return, !listHasFocus || press.phase == .repeat { return .ignored }
        let key: ListKeys.Key = switch press.key {
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .returnKey
        default: .character(press.characters)
        }
        switch keys.handle(key) {
        case .unhandled: return .ignored
        case .pending: return .handled
        case let .command(command):
            switch command {
            case .up: model.moveSelection(by: -1)
            case .down: model.moveSelection(by: 1)
            case .first: model.selection = model.findings.first?.id
            case .last: model.selection = model.findings.last?.id
            case .open: open()
            case .copy: model.selected.map(copy)
            }
            return .handled
        }
    }

    private func open() {
        guard let finding = model.selected else { return }
        switch finding.status {
        case .draft: editing = finding.id
        case let .posted(url): NSWorkspace.shared.open(url)
        case .skipped, .posting: break
        }
    }

    private func copy(_ finding: ReviewFinding) {
        if case let .posted(url) = finding.status {
            PullRequestPalette.copyToPasteboard(url.absoluteString)
        } else {
            PullRequestPalette.copyToPasteboard(finding.location ?? finding.reply)
        }
    }

    private var paletteActions: [PaletteEntry] {
        var entries: [PaletteEntry] = []
        if let finding = model.selected {
            let detail = finding.location ?? reference
            switch finding.status {
            case .draft:
                if finding.canPost, model.changes != nil {
                    entries.append(.action("draft-replies/post", title: "Post Comment", detail: detail, systemImage: "paperplane", shortcut: "⌘↵") {
                        act(on: finding, model.post)
                    })
                }
                entries.append(.action("draft-replies/edit", title: "Edit Reply", detail: detail, systemImage: "pencil", shortcut: "↵", perform: open))
                entries.append(.action("draft-replies/skip", title: "Skip Finding", detail: detail, systemImage: "forward", shortcut: "s") {
                    act(on: finding, model.toggleSkipped)
                })
            case .skipped:
                entries.append(.action("draft-replies/skip", title: "Bring Back Finding", detail: detail, systemImage: "arrow.uturn.backward", shortcut: "s") {
                    act(on: finding, model.toggleSkipped)
                })
            case .posted:
                entries.append(.action("draft-replies/open", title: "Open Comment", detail: detail, systemImage: "safari", shortcut: "↵", perform: open))
            case .posting:
                break
            }
        }
        if model.review?.canOpenSession == true {
            entries.append(.action("draft-replies/terminal", title: "Open Review in \(model.terminal.name)", detail: reference, systemImage: "terminal", shortcut: "t") {
                model.openSession()
            })
        }
        entries.append(.action("draft-replies/back", title: "Back to Pull Requests", systemImage: "chevron.left", shortcut: "esc", perform: close))
        return entries
    }
}

private struct FindingCard: View {
    let finding: ReviewFinding
    /// Nil until it's known.
    let place: CommentPlace?
    let isSelected: Bool
    @Binding var reply: String
    let editing: FocusState<ReviewFinding.ID?>.Binding
    let leave: () -> Void
    let post: () -> Void
    let postOnPullRequest: () -> Void
    let toggleSkipped: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                severityBadge
                Text(finding.location ?? "Whole pull request")
                    .textStyle(finding.location == nil ? .body : .code)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(finding.location ?? "")
                Spacer(minLength: Spacing.sm)
                statusBadge
            }
            Text(finding.problem)
                .textStyle(.body)
                .foregroundStyle(finding.status == .skipped ? Color.textSecondary : Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            switch finding.status {
            case .draft: draft
            case .posting, .posted: posted
            case .skipped:
                Button(action: toggleSkipped) { label("Bring back", "arrow.uturn.backward", "s") }
                    .buttonStyle(.nexus(.secondary))
                    .listButton(action: toggleSkipped)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .overlay {
                    if isSelected { RoundedRectangle(cornerRadius: Radius.lg).fill(Color.accent.opacity(Opacity.tint)) }
                }
                .overlay { RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Color.border, lineWidth: Size.border) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var severityBadge: Badge {
        switch finding.severity {
        case .important: Badge(label: "Important", variant: .warning, systemImage: "exclamationmark.triangle")
        case .minor: Badge(label: "Minor", systemImage: "info.circle")
        }
    }

    @ViewBuilder private var statusBadge: some View {
        switch finding.status {
        case .draft: EmptyView()
        case .skipped: Badge(label: "Skipped", systemImage: "forward")
        case .posting: Badge(label: "Posting", systemImage: "hourglass")
        case .posted: Badge(label: "Posted", variant: .success, systemImage: "checkmark.circle")
        }
    }

    @ViewBuilder private var draft: some View {
        NexusTextEditor(label: "Draft reply", text: $reply, help: placeText, focus: editing, id: finding.id, leave: leave)
        if let error = finding.postError {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                Text(error)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .textStyle(.caption)
            .foregroundStyle(Color.error)
            .accessibilityElement(children: .combine)
        }
        HStack(spacing: Spacing.sm) {
            Button(action: postOnce) {
                HStack(spacing: Spacing.xs) {
                    Label("Post comment", systemImage: "paperplane")
                    if isSelected { ShortcutHint("⌘↵", onAccent: true) }
                }
            }
            .buttonStyle(.nexus(isSelected ? .primary : .secondary))
            .keyboardShortcut(isSelected ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .listButton(action: post)
            .disabled(place == nil || !finding.canPost)
            .help("Post comment (⌘↵)")
            if finding.postError != nil, let place, place != .pullRequest {
                Button("Post on the pull request instead", action: postOnPullRequest)
                    .buttonStyle(.nexus(.secondary))
                    .listButton(action: postOnPullRequest)
                    .disabled(!finding.canPost)
            }
            Button(action: toggleSkipped) { label("Skip", "forward", "s") }
                .buttonStyle(.nexus(.secondary))
                .listButton(action: toggleSkipped)
                .help("Skip (s)")
        }
    }

    /// A post selects the next reply, so holding ⌘↵ down would post them all.
    private func postOnce() {
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        post()
    }

    @ViewBuilder private var posted: some View {
        CodeBlock(text: finding.reply)
        if case let .posted(url) = finding.status {
            Button { NSWorkspace.shared.open(url) } label: { label("Open comment", "safari", "↵") }
                .buttonStyle(.nexus(.secondary))
                .listButton { NSWorkspace.shared.open(url) }
                .help("Open the comment on GitHub (↵)")
        }
    }

    private func label(_ title: String, _ systemImage: String, _ shortcut: String) -> some View {
        HStack(spacing: Spacing.xs) {
            Label(title, systemImage: systemImage)
            if isSelected { ShortcutHint(shortcut) }
        }
    }

    private var placeText: String {
        guard let place else { return "Checking where this comment can go…" }
        return finding.placeDescription(place)
    }
}

nonisolated extension ReviewFinding {
    /// Where the comment goes, and what Nexus writes before the reply.
    func placeDescription(_ place: CommentPlace) -> String {
        let prefix = commentPrefix(at: place).map { " It starts with \($0.replacing("`", with: ""))." } ?? ""
        return switch place {
        case let .line(_, line): "Comments on line \(line)."
        case .file where line == nil: "Comments on the file."
        case .file: "Comments on the file, since line \(line ?? 0) isn't part of the changes.\(prefix)"
        case .pullRequest where file == nil || commentsOnPullRequest: "Comments on the pull request.\(prefix)"
        case .pullRequest: "Comments on the pull request, since the file isn't part of the changes.\(prefix)"
        }
    }
}
