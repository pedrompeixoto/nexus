import SwiftUI

/// The sidebar's items, in order. Item n is reachable with ⌘n, so adding a
/// view means adding a case here and its view in `AppShell.detail`.
enum SidebarItem: String, CaseIterable, Identifiable {
    case pullRequests

    var id: Self { self }

    var title: String {
        switch self {
        case .pullRequests: "Pull requests"
        }
    }

    var systemImage: String {
        switch self {
        case .pullRequests: "arrow.triangle.pull"
        }
    }

    /// ⌘1 to ⌘9, by position. Items past the ninth have no shortcut.
    var shortcutKey: KeyEquivalent? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return nil }
        return KeyEquivalent(Character(String(index + 1)))
    }

    var shortcutHint: String? {
        shortcutKey.map { "⌘\($0.character)" }
    }
}

/// Which sidebar item each window shows. One per window.
@Observable
final class AppNavigation {
    var selection: SidebarItem? = .pullRequests
}
