import AppKit

extension PullRequest {
    var paletteID: String { "pull-request/\(id)" }
    nonisolated var reference: String { "\(repository)#\(number)" }
    var systemImage: String { isDraft ? "circle.dashed" : "arrow.triangle.pull" }
}

enum PullRequestPalette {
    static let group = "Pull requests"

    /// Registered where the model lives, so the pull requests are found from
    /// every screen, even before the Pull requests view first appears.
    static func itemSource(
        _ model: PullRequestsModel,
        recents: RecentItems,
        open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        copy: @escaping @MainActor (String) -> Void = copyToPasteboard
    ) -> PaletteRegistry.Source {
        PaletteRegistry.Source(id: "pullRequests/items", screen: nil, items: {
            items(
                model.loadedRows,
                open: { pr in
                    recents.add(pr.paletteID)
                    open(pr.url)
                },
                copyLink: { copy($0.url.absoluteString) }
            )
        }, actions: { [] })
    }

    static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func items(
        _ pullRequests: [PullRequest],
        open: @escaping (PullRequest) -> Void,
        copyLink: @escaping (PullRequest) -> Void
    ) -> [PaletteEntry] {
        pullRequests.map { pr in
            .item(
                pr.paletteID,
                group: group,
                title: pr.title,
                detail: pr.reference,
                systemImage: pr.systemImage,
                actions: [
                    .action("\(pr.paletteID)/open", title: "Open in Browser", systemImage: "safari") { open(pr) },
                    .action("\(pr.paletteID)/copy-link", title: "Copy Link", systemImage: "link", shortcut: "⇧⌘C") { copyLink(pr) },
                ],
                open: { open(pr) }
            )
        }
    }

    static func searchActions(isSearching: Bool, focus: @escaping () -> Void, clear: @escaping () -> Void) -> [PaletteEntry] {
        var actions: [PaletteEntry] = [
            .action("pull-requests/search", title: "Search…", systemImage: "magnifyingglass", shortcut: "/", perform: focus),
        ]
        if isSearching {
            actions.append(.action("pull-requests/clear-search", title: "Clear Search", systemImage: "xmark", shortcut: "esc", perform: clear))
        }
        return actions
    }

    static func filterActions(
        _ filters: PullRequestFilters,
        show: @escaping () -> Void,
        toggle: @escaping (PullRequestFilters.Option) -> Void,
        clear: @escaping () -> Void
    ) -> [PaletteEntry] {
        var actions: [PaletteEntry] = [
            .action("pull-requests/filter", title: "Filter…", systemImage: "line.3.horizontal.decrease", shortcut: "f", perform: show),
        ]
        if filters.isActive {
            actions.append(.action("pull-requests/clear-filters", title: "Clear Filters", systemImage: "xmark", shortcut: "F", perform: clear))
        }
        return actions + PullRequestFilters.Option.all.map { option in
            let name = "\(option.group.title): \(option.title)"
            let isOn = filters.contains(option)
            return .action(
                "pull-requests/filter-\(option.id)", title: isOn ? "Remove Filter \(name)" : "Filter by \(name)",
                systemImage: isOn ? "checkmark.square" : "square"
            ) { toggle(option) }
        }
    }

    static func actions(
        selected: PullRequest?,
        failedPages: [PullRequestSection] = [],
        refresh: @escaping () -> Void,
        retryPage: @escaping (PullRequestSection) -> Void = { _ in },
        open: @escaping (PullRequest) -> Void,
        copyLink: @escaping (PullRequest) -> Void
    ) -> [PaletteEntry] {
        var actions: [PaletteEntry] = [
            .action("pull-requests/refresh", title: "Refresh", systemImage: "arrow.clockwise", shortcut: "⌘R", perform: refresh),
        ]
        actions += failedPages.map { section in
            .action("pull-requests/retry-\(section)", title: "Retry Loading \(section.title)", systemImage: "arrow.clockwise") {
                retryPage(section)
            }
        }
        if let pr = selected {
            actions += [
                .action("pull-requests/open", title: "Open in Browser", detail: pr.reference, systemImage: "safari", shortcut: "↵") {
                    open(pr)
                },
                .action("pull-requests/copy-link", title: "Copy Link", detail: pr.reference, systemImage: "link", shortcut: "⇧⌘C") {
                    copyLink(pr)
                },
            ]
        }
        return actions
    }
}
