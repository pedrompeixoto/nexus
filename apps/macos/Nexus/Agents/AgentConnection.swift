import Foundation
import Observation

@Observable
final class AgentConnection {
    enum State: Equatable {
        case checking
        case connected
        case partlyConnected
        case notConnected
        case unreadable(String)
    }

    private(set) var state: State = .checking
    private(set) var actionError: String?
    private(set) var canUndoDisconnect = false
    /// The user's own telemetry setting that keeps Nexus from adding its.
    private(set) var telemetryConflict: String?

    @ObservationIgnored let hooks: ClaudeCodeHooks
    @ObservationIgnored let installer: HookHelperInstaller

    init(
        hooks: ClaudeCodeHooks = ClaudeCodeHooks(settingsURL: ClaudeCodeHooks.defaultSettingsURL, helperURL: AgentPaths.helper, telemetry: ClaudeCodeTelemetry(port: AgentPaths.telemetryPort)),
        installer: HookHelperInstaller = HookHelperInstaller(bundled: AgentPaths.bundledHelper, installed: AgentPaths.helper)
    ) {
        self.hooks = hooks
        self.installer = installer
    }

    var isConnected: Bool { state == .connected }

    var settingsPath: String {
        let path = hooks.settingsURL.path(percentEncoded: false)
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count).drop { $0 == "/" } : path
    }

    var preview: String { hooks.entry.formatted() }

    /// The events Connect would add the hook to.
    var eventsToAdd: [String] {
        switch state {
        case .partlyConnected:
            (try? JSONValue.parse(Data(contentsOf: hooks.settingsURL))).map(hooks.missingEvents(in:)) ?? ClaudeCodeAdapter.hookEvents
        default:
            ClaudeCodeAdapter.hookEvents
        }
    }

    /// The variables Connect would add, or nil if there are none to add.
    var telemetryPreview: String? {
        guard let telemetry = hooks.telemetry, telemetryConflict == nil else { return nil }
        if case .partlyConnected = state, let settings = try? JSONValue.parse(Data(contentsOf: hooks.settingsURL)), !hooks.isTelemetryMissing(in: settings) {
            return nil
        }
        return telemetry.preview.formatted()
    }

    func refresh() {
        telemetryConflict = try? hooks.telemetryConflict()
        do {
            state = switch try hooks.connection() {
            case .connected: .connected
            case .partlyConnected: .partlyConnected
            case .notConnected: .notConnected
            }
        } catch {
            state = .unreadable(error.message)
        }
        if state != .notConnected { canUndoDisconnect = false }
    }

    func connect() {
        do {
            try installer.install()
            try hooks.connect()
            actionError = nil
        } catch let error as HookSettingsError {
            actionError = error.message
        } catch {
            actionError = "Can't install the hook helper: \(error.localizedDescription)"
        }
        refresh()
    }

    func disconnect() {
        do {
            try hooks.disconnect()
            actionError = nil
        } catch {
            actionError = error.message
        }
        refresh()
        canUndoDisconnect = state == .notConnected && actionError == nil
    }

    func undoDisconnect() {
        guard canUndoDisconnect else { return }
        connect()
    }
}
