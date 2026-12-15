import Foundation

struct PaletteEntry: Identifiable {
    enum Kind {
        case screen, action, item

        var verb: String {
            switch self {
            case .screen: "go to"
            case .action: "run"
            case .item: "open"
            }
        }
    }

    let id: String
    let kind: Kind
    let title: String
    var detail: String?
    var systemImage: String
    var shortcut: String?
    var group: String
    var actions: [PaletteEntry] = []
    let perform: () -> Void
}

extension PaletteEntry {
    static let screensGroup = "Screens"
    static let actionsGroup = "Actions"
    static let recentGroup = "Recent"

    static func action(
        _ id: String,
        title: String,
        detail: String? = nil,
        systemImage: String,
        shortcut: String? = nil,
        perform: @escaping () -> Void
    ) -> PaletteEntry {
        PaletteEntry(
            id: id, kind: .action, title: title, detail: detail, systemImage: systemImage,
            shortcut: shortcut, group: actionsGroup, perform: perform
        )
    }

    static func item(
        _ id: String,
        group: String,
        title: String,
        detail: String? = nil,
        systemImage: String,
        actions: [PaletteEntry] = [],
        open: @escaping () -> Void
    ) -> PaletteEntry {
        PaletteEntry(
            id: id, kind: .item, title: title, detail: detail, systemImage: systemImage,
            group: group, actions: actions, perform: open
        )
    }

    static func screen(_ screen: SidebarItem, navigate: @escaping (SidebarItem) -> Void) -> PaletteEntry {
        PaletteEntry(
            id: "screen/\(screen.rawValue)", kind: .screen, title: screen.title, systemImage: screen.systemImage,
            shortcut: screen.shortcutHint, group: screensGroup, perform: { navigate(screen) }
        )
    }
}
