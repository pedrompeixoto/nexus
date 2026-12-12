import Foundation

extension PullRequest {
    var paletteID: String { "pull-request/\(id)" }
    var reference: String { "\(repository)#\(number)" }
    var systemImage: String { isDraft ? "circle.dashed" : "arrow.triangle.pull" }
}

enum PullRequestPalette {
    static let group = "Pull requests"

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

    static func actions(
        selected: PullRequest?,
        refresh: @escaping () -> Void,
        open: @escaping (PullRequest) -> Void,
        copyLink: @escaping (PullRequest) -> Void
    ) -> [PaletteEntry] {
        var actions: [PaletteEntry] = [
            .action("pull-requests/refresh", title: "Refresh", systemImage: "arrow.clockwise", shortcut: "⌘R", perform: refresh),
        ]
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
