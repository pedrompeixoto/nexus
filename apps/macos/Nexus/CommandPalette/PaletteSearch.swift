import Foundation

struct PaletteRow: Identifiable {
    let entry: PaletteEntry
    let group: String
    var titleMatches: [Int] = []
    var detailMatches: [Int] = []

    var id: String { "\(group)/\(entry.id)" }

    func hints(isSelected: Bool) -> [String] {
        var hints = entry.shortcut.map { [$0] } ?? []
        if isSelected, entry.shortcut != "↵" {
            hints.append("↵")
        }
        return hints
    }
}

struct PaletteGroup: Identifiable {
    let title: String
    let rows: [PaletteRow]

    var id: String { title }
}

struct PaletteSearchable {
    let entry: PaletteEntry
    let title: FuzzyText
    let detail: FuzzyText?

    init(_ entry: PaletteEntry) {
        self.entry = entry
        title = FuzzyText(entry.title)
        // An action's detail names what it acts on, such as the selected pull
        // request, so searching for that finds the item instead.
        detail = entry.kind == .item ? entry.detail.map(FuzzyText.init) : nil
    }
}

enum PaletteSearch {
    static let maxResults = 50

    /// Falls back to the screens when there's nothing recent and no actions,
    /// so an empty query never shows an empty palette.
    static func emptyQueryGroups(_ catalog: PaletteCatalog) -> [PaletteGroup] {
        let groups = [
            PaletteGroup(title: PaletteEntry.recentGroup, rows: catalog.recent.map { PaletteRow(entry: $0, group: PaletteEntry.recentGroup) }),
            PaletteGroup(title: PaletteEntry.actionsGroup, rows: catalog.actions.map { PaletteRow(entry: $0, group: PaletteEntry.actionsGroup) }),
        ].filter { !$0.rows.isEmpty }
        guard groups.isEmpty else { return groups }
        let screens = catalog.screens.map { PaletteRow(entry: $0, group: PaletteEntry.screensGroup) }
        return screens.isEmpty ? [] : [PaletteGroup(title: PaletteEntry.screensGroup, rows: screens)]
    }

    /// Groups follow their best match, so the first row is the best result.
    static func groups(matching query: String, in entries: [PaletteSearchable]) -> [PaletteGroup] {
        var groupOrder: [String] = []
        var rowsByGroup: [String: [(row: PaletteRow, score: Int)]] = [:]
        for (row, score) in rankedRows(matching: query, in: entries) {
            if rowsByGroup[row.group] == nil { groupOrder.append(row.group) }
            rowsByGroup[row.group, default: []].append((row, score))
        }
        let ranked = groupOrder.enumerated().sorted { a, b in
            let scoreA = rowsByGroup[a.element]![0].score, scoreB = rowsByGroup[b.element]![0].score
            return scoreA != scoreB ? scoreA > scoreB : a.offset < b.offset
        }
        var remaining = maxResults
        var groups: [PaletteGroup] = []
        for (_, title) in ranked where remaining > 0 {
            let rows = rowsByGroup[title]!.prefix(remaining).map(\.row)
            remaining -= rows.count
            groups.append(PaletteGroup(title: title, rows: rows))
        }
        return groups
    }

    static func actionGroups(matching query: String, of item: PaletteEntry) -> [PaletteGroup] {
        let rows = rankedRows(matching: query, in: item.actions.map(PaletteSearchable.init)).map { scored in
            PaletteRow(entry: scored.row.entry, group: item.title, titleMatches: scored.row.titleMatches, detailMatches: scored.row.detailMatches)
        }
        return rows.isEmpty ? [] : [PaletteGroup(title: item.title, rows: rows)]
    }

    private static func rankedRows(matching query: String, in entries: [PaletteSearchable]) -> [(row: PaletteRow, score: Int)] {
        let needle = FuzzyMatcher.needle(query)
        var scored: [(row: PaletteRow, score: Int, order: Int)] = []
        for (order, candidate) in entries.enumerated() {
            let title = FuzzyMatcher.match(needle, in: candidate.title)
            let detail = candidate.detail.flatMap { FuzzyMatcher.match(needle, in: $0) }
            var row = PaletteRow(entry: candidate.entry, group: candidate.entry.group)
            let score: Int
            if let title, title.score >= (detail?.score ?? .min) {
                row.titleMatches = title.positions
                score = title.score
            } else if let detail {
                row.detailMatches = detail.positions
                score = detail.score
            } else {
                continue
            }
            scored.append((row, score, order))
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            .map { ($0.row, $0.score) }
    }
}
