import Foundation

final class RecentItems {
    static let key = "commandPaletteRecentItems"
    /// More are kept than shown, so items that are no longer loaded, such as
    /// merged pull requests, leave room for older ones.
    static let limit = 20
    static let shown = 5

    private(set) var ids: [String]
    private let store: any SettingsStore

    init(store: any SettingsStore = UserDefaults.standard) {
        self.store = store
        ids = store.string(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    func add(_ id: String) {
        ids = Array(([id] + ids.filter { $0 != id }).prefix(Self.limit))
        if let data = try? JSONEncoder().encode(ids) {
            store.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
        }
    }
}
