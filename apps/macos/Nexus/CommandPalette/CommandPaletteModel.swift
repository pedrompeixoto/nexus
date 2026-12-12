import AppKit
import Observation

enum PaletteKey: Equatable {
    case up, down, run, tab, backTab, close

    /// The query field's key bindings send these, so ⌃p and ⌃n arrive as
    /// `moveUp:` and `moveDown:`, and esc as `cancelOperation:`.
    init?(command: Selector) {
        switch command {
        case #selector(NSResponder.moveUp(_:)): self = .up
        case #selector(NSResponder.moveDown(_:)): self = .down
        case #selector(NSResponder.insertNewline(_:)): self = .run
        case #selector(NSResponder.insertTab(_:)): self = .tab
        case #selector(NSResponder.insertBacktab(_:)): self = .backTab
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)): self = .close
        default: return nil
        }
    }
}

struct PaletteRun {
    let perform: () -> Void
    let recentID: String?
}

@Observable
final class CommandPaletteModel {
    enum Outcome {
        case handled
        case close
        case run(PaletteRun)
    }

    var query = "" {
        didSet {
            guard query != oldValue, !isSettingQuery else { return }
            refresh()
        }
    }

    private(set) var groups: [PaletteGroup] = []
    private(set) var rows: [PaletteRow] = []
    private(set) var selectedIndex = 0
    private(set) var actionsTarget: PaletteEntry?

    @ObservationIgnored private let catalog: PaletteCatalog
    @ObservationIgnored private let searchable: [PaletteSearchable]
    @ObservationIgnored private var browsePlace: (query: String, index: Int)?
    @ObservationIgnored private var isSettingQuery = false

    init(catalog: PaletteCatalog) {
        self.catalog = catalog
        searchable = (catalog.screens + catalog.actions + catalog.items).map(PaletteSearchable.init)
        refresh()
    }

    var selectedRow: PaletteRow? {
        rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
    }

    var placeholder: String {
        actionsTarget == nil ? "Search screens, actions and items" : "Search actions"
    }

    func handle(_ key: PaletteKey) -> Outcome {
        switch key {
        case .up:
            selectedIndex = max(selectedIndex - 1, 0)
        case .down:
            selectedIndex = min(selectedIndex + 1, max(rows.count - 1, 0))
        case .run:
            guard let row = selectedRow else {
                clearQuery()
                return .handled
            }
            return run(row)
        case .tab:
            if actionsTarget == nil { showActions() } else { leaveActions() }
        case .backTab:
            leaveActions()
        case .close:
            return .close
        }
        return .handled
    }

    func run(_ row: PaletteRow) -> Outcome {
        let recentID = actionsTarget?.id ?? (row.entry.kind == .item ? row.entry.id : nil)
        return .run(PaletteRun(perform: row.entry.perform, recentID: recentID))
    }

    func clearQuery() {
        setQuery("", selecting: 0)
    }

    private func showActions() {
        guard let entry = selectedRow?.entry, !entry.actions.isEmpty else { return }
        browsePlace = (query, selectedIndex)
        actionsTarget = entry
        setQuery("", selecting: 0)
    }

    private func leaveActions() {
        guard actionsTarget != nil else { return }
        actionsTarget = nil
        let place = browsePlace ?? ("", 0)
        browsePlace = nil
        setQuery(place.query, selecting: place.index)
    }

    private func setQuery(_ newQuery: String, selecting index: Int) {
        isSettingQuery = true
        query = newQuery
        isSettingQuery = false
        refresh(selecting: index)
    }

    private func refresh(selecting index: Int = 0) {
        if let actionsTarget {
            groups = PaletteSearch.actionGroups(matching: query, of: actionsTarget)
        } else if query.allSatisfy(\.isWhitespace) {
            groups = PaletteSearch.emptyQueryGroups(catalog)
        } else {
            groups = PaletteSearch.groups(matching: query, in: searchable)
        }
        rows = groups.flatMap(\.rows)
        selectedIndex = min(index, max(rows.count - 1, 0))
    }
}
