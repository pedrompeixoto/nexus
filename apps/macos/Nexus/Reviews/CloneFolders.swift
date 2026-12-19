import AppKit
import Foundation
import Observation

/// Where the user's clone of each repository is. Asked for once, then
/// remembered for everything that runs an agent on it.
@Observable
final class CloneFolders {
    static let key = "reviewFolders"

    /// Such as `owner/repo` → its top folder.
    private(set) var paths: [String: String]
    @ObservationIgnored private let store: any SettingsStore
    @ObservationIgnored private let chooseFolder: @MainActor (_ repository: String, _ start: URL?) async -> URL?

    init(
        store: any SettingsStore = UserDefaults.standard,
        chooseFolder: @escaping @MainActor (_ repository: String, _ start: URL?) async -> URL? = CloneFolders.chooseWithPanel
    ) {
        self.store = store
        self.chooseFolder = chooseFolder
        paths = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    subscript(repository: String) -> String? { paths[repository] }

    func remember(_ folder: URL, for repository: String) {
        paths[repository] = folder.path
        store.set(try? JSONEncoder().encode(paths), forKey: Self.key)
    }

    /// Nil if the user cancels.
    func choose(for repository: String) async -> URL? {
        await chooseFolder(repository, paths.values.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
    }

    static func chooseWithPanel(repository: String, start: URL?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = "Choose your local clone of \(repository). Nexus remembers it."
        panel.prompt = "Choose"
        panel.directoryURL = start
        let response = if let window = NSApp.keyWindow {
            await panel.beginSheetModal(for: window)
        } else {
            panel.runModal()
        }
        return response == .OK ? panel.url : nil
    }
}
