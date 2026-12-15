import AppKit

extension AgentSession {
    var paletteID: String { "agent/\(id)" }
    var systemImage: String { isSubagent ? "arrow.turn.down.right" : "terminal" }
}

enum AgentPalette {
    static let group = "Agents"

    /// Registered where the model lives, so agents are found from every
    /// screen, even before the Agents view first appears.
    static func itemSource(
        _ model: AgentsModel,
        preferences: AgentPreferences,
        recents: RecentItems,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        copy: @escaping @MainActor (String) -> Void = PullRequestPalette.copyToPasteboard,
        show: @escaping (String) -> Void
    ) -> PaletteRegistry.Source {
        PaletteRegistry.Source(id: "agents/items", screen: nil, items: {
            model.rows.map { row in
                let session = row.session
                let url = session.issue.flatMap(preferences.issueURL)
                return .item(
                    session.paletteID,
                    group: group,
                    title: session.displayName,
                    detail: [session.status.title, session.folderName, session.branch].compactMap { $0 }.joined(separator: " · "),
                    systemImage: session.systemImage,
                    actions: sessionActions(
                        session,
                        openIssue: url.map { url in { openURL(url) } },
                        copyLink: url.map { url in { copy(url.absoluteString) } },
                        copy: copy
                    ),
                    open: {
                        recents.add(session.paletteID)
                        show(session.id)
                    }
                )
            }
        }, actions: { [] })
    }

    /// The same actions as a session's context menu. Without `openIssue` or
    /// `copyLink`, the Linear workspace isn't set or the branch names no issue.
    static func sessionActions(
        _ session: AgentSession,
        openIssue: (() -> Void)?,
        copyLink: (() -> Void)?,
        copy: @escaping @MainActor (String) -> Void,
        openShortcut: String? = nil
    ) -> [PaletteEntry] {
        let name = session.displayName
        var actions: [PaletteEntry] = []
        if let issue = session.issue, let openIssue {
            actions.append(.action("\(session.paletteID)/open-issue", title: "Open \(issue.id) in Linear", detail: name, systemImage: "safari", shortcut: openShortcut, perform: openIssue))
        }
        if let copyLink {
            actions.append(.action("\(session.paletteID)/copy-link", title: "Copy Link", detail: name, systemImage: "link", shortcut: "⇧⌘C", perform: copyLink))
        }
        if let branch = session.branch {
            actions.append(.action(
                "\(session.paletteID)/copy-branch", title: "Copy Branch", detail: name, systemImage: "arrow.triangle.branch",
                shortcut: copyLink == nil ? "⇧⌘C" : nil
            ) { copy(branch) })
        }
        actions.append(.action("\(session.paletteID)/copy-session-id", title: "Copy Session ID", detail: name, systemImage: "doc.on.doc") { copy(session.sessionID) })
        if let cwd = session.cwd {
            actions.append(.action("\(session.paletteID)/show-folder", title: "Show Folder in Finder", detail: name, systemImage: "folder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
            })
        }
        return actions
    }
}
