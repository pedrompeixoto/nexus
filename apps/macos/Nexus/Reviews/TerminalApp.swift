import AppKit
import Observation

/// A terminal that runs a session's script in a new window when asked to open it.
nonisolated struct TerminalApp: Identifiable, Hashable, Codable, Sendable {
    /// Its bundle identifier.
    let id: String
    let name: String

    static let terminal = TerminalApp(id: "com.apple.Terminal", name: "Terminal")
    static let ghostty = TerminalApp(id: "com.mitchellh.ghostty", name: "Ghostty")
    static let iTerm = TerminalApp(id: "com.googlecode.iterm2", name: "iTerm2")
    static let supported = [terminal, ghostty, iTerm]

    private static let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

    /// Nil if it isn't installed.
    var url: URL? { self == .terminal ? Self.terminalURL : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    @MainActor func open(_ script: URL) {
        NSWorkspace.shared.open([script], withApplicationAt: url ?? Self.terminalURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Brings it to the front.
    @MainActor func show() {
        NSWorkspace.shared.openApplication(at: url ?? Self.terminalURL, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Which terminal the sessions of reviews and babysitters open in.
@Observable
final class TerminalSettings {
    static let key = "terminal"

    /// Always has Terminal, which comes with macOS.
    private(set) var installed: [TerminalApp] = [.terminal]
    /// Kept while it isn't installed, such as during an update.
    private var chosenID: String?
    @ObservationIgnored private let store: any SettingsStore
    @ObservationIgnored private let isInstalled: (TerminalApp) -> Bool

    init(store: any SettingsStore = UserDefaults.standard, isInstalled: @escaping (TerminalApp) -> Bool = { $0.url != nil }) {
        self.store = store
        self.isInstalled = isInstalled
        chosenID = store.string(forKey: Self.key)
        refresh()
    }

    /// The chosen one, or Terminal if that isn't installed.
    var current: TerminalApp {
        get { installed.first { $0.id == chosenID } ?? .terminal }
        set {
            chosenID = newValue.id
            store.set(newValue.id, forKey: Self.key)
        }
    }

    /// Looks again at what's installed.
    func refresh() {
        let found = TerminalApp.supported.filter { $0 == .terminal || isInstalled($0) }
        if found != installed { installed = found }
    }
}
