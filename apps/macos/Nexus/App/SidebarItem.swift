import SwiftUI

/// Items get ⌘1–⌘9 by position. A new case also needs its view in
/// `AppShell.detail`.
enum SidebarItem: String, CaseIterable, Identifiable {
    case pullRequests
    case dotfiles
    case agents

    var id: Self { self }

    var title: String {
        switch self {
        case .pullRequests: "Pull requests"
        case .dotfiles: "Dotfiles"
        case .agents: "Agents"
        }
    }

    var systemImage: String {
        switch self {
        case .pullRequests: "arrow.triangle.pull"
        case .dotfiles: "terminal"
        case .agents: "sparkles"
        }
    }

    var shortcutKey: KeyEquivalent? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return nil }
        return KeyEquivalent(Character(String(index + 1)))
    }

    var shortcutHint: String? {
        shortcutKey.map { "⌘\($0.character)" }
    }
}

@Observable
final class AppNavigation {
    var selection: SidebarItem?
    /// The pull request whose draft replies take the list's place.
    var draftReplies: PullRequest.ID?

    init(selection: SidebarItem? = .pullRequests) {
        self.selection = selection
    }
}
