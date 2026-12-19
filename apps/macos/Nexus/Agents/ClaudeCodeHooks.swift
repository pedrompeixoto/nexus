import Darwin
import Foundation

nonisolated enum HookConnection: Equatable, Sendable {
    case connected, partlyConnected, notConnected
}

nonisolated enum HookSettingsError: Error, Equatable {
    case invalidJSON(String)
    case unexpectedShape(String)
    case fileSystem(String)

    var message: String {
        switch self {
        case let .invalidJSON(detail): "settings.json isn't valid JSON (\(detail)). Fix it, then try again."
        case let .unexpectedShape(detail): "settings.json has \(detail), so Nexus won't change it."
        case let .fileSystem(detail): detail
        }
    }
}

/// Adds Nexus's hook to Claude Code's settings and takes it out again. Nexus
/// finds its own entries by the helper's path in their command, and never
/// changes another key or hook.
nonisolated struct ClaudeCodeHooks: Sendable {
    static let timeoutSeconds = 2

    let settingsURL: URL
    let helperURL: URL
    /// Nil leaves telemetry out.
    var telemetry: ClaudeCodeTelemetry?

    static var defaultSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    var backupURL: URL {
        settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.nexus-backup")
    }

    /// Single-quoted for the shell that Claude Code runs hook commands in.
    var quotedHelperPath: String {
        "'" + helperURL.path(percentEncoded: false).replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    var command: String { "\(quotedHelperPath) \(AgentSource.claudeCode.rawValue)" }

    var entry: JSONValue {
        .object([.init(key: "hooks", value: .array([.object([
            .init(key: "type", value: .string("command")),
            .init(key: "command", value: .string(command)),
            .init(key: "timeout", value: .number(String(Self.timeoutSeconds))),
        ])]))])
    }

    func isNexusCommand(_ command: String) -> Bool {
        command.hasPrefix(quotedHelperPath)
    }

    func connection() throws(HookSettingsError) -> HookConnection {
        connection(of: try read().value)
    }

    func connection(of settings: JSONValue) -> HookConnection {
        let missing = missingEvents(in: settings)
        if missing.isEmpty { return isTelemetryMissing(in: settings) ? .partlyConnected : .connected }
        return missing.count == ClaudeCodeAdapter.hookEvents.count ? .notConnected : .partlyConnected
    }

    func missingEvents(in settings: JSONValue) -> [String] {
        ClaudeCodeAdapter.hookEvents.filter { event in
            !(settings["hooks"]?[event]?.arrayValue ?? []).contains { group in
                (group["hooks"]?.arrayValue ?? []).contains { isNexusCommand($0["command"]?.stringValue ?? "") }
            }
        }
    }

    func isTelemetryMissing(in settings: JSONValue) -> Bool {
        telemetry.map { $0.conflict(in: settings) == nil && !$0.isSet(in: settings) } ?? false
    }

    /// A telemetry setting of the user's own that keeps Nexus from adding its.
    func telemetryConflict() throws(HookSettingsError) -> String? {
        guard let telemetry else { return nil }
        return telemetry.conflict(in: try read().value)
    }

    func connect() throws(HookSettingsError) {
        let current = try read()
        var merged = try adding(to: current.value)
        if let telemetry { merged = try telemetry.adding(to: merged) }
        guard merged != current.value else { return }
        try write(merged, replacing: current)
    }

    @discardableResult
    func disconnect() throws(HookSettingsError) -> Bool {
        let current = try read()
        var (remaining, removed) = removing(from: current.value)
        if let telemetry {
            let (withoutTelemetry, removedTelemetry) = telemetry.removing(from: remaining)
            remaining = withoutTelemetry
            removed = removed || removedTelemetry
        }
        guard removed else { return false }
        try write(remaining, replacing: current)
        return true
    }

    func adding(to settings: JSONValue) throws(HookSettingsError) -> JSONValue {
        guard case var .object(root) = settings else { throw .unexpectedShape("a top level that isn't an object") }
        var hooks: [JSONValue.Member] = []
        let hooksIndex = root.lastIndex { $0.key == "hooks" }
        if let hooksIndex {
            guard case let .object(existing) = root[hooksIndex].value else { throw .unexpectedShape("\"hooks\" that isn't an object") }
            hooks = existing
        }
        for event in missingEvents(in: settings) {
            if let index = hooks.lastIndex(where: { $0.key == event }) {
                guard case var .array(groups) = hooks[index].value else { throw .unexpectedShape("hooks for \(event) that aren't a list") }
                groups.append(entry)
                hooks[index].value = .array(groups)
            } else {
                hooks.append(.init(key: event, value: .array([entry])))
            }
        }
        if let hooksIndex {
            root[hooksIndex].value = .object(hooks)
        } else {
            root.append(.init(key: "hooks", value: .object(hooks)))
        }
        return .object(root)
    }

    /// Takes out every handler that runs Nexus's helper, then any group,
    /// event and `hooks` key that only Nexus's handlers had filled.
    func removing(from settings: JSONValue) -> (JSONValue, removed: Bool) {
        guard case var .object(root) = settings,
              let hooksIndex = root.lastIndex(where: { $0.key == "hooks" }),
              case let .object(events) = root[hooksIndex].value
        else { return (settings, false) }

        var removedAny = false
        var keptEvents: [JSONValue.Member] = []
        for event in events {
            guard case let .array(groups) = event.value else {
                keptEvents.append(event)
                continue
            }
            var removedHere = false
            var keptGroups: [JSONValue] = []
            for group in groups {
                guard case var .object(fields) = group,
                      let handlersIndex = fields.lastIndex(where: { $0.key == "hooks" }),
                      case let .array(handlers) = fields[handlersIndex].value
                else {
                    keptGroups.append(group)
                    continue
                }
                let kept = handlers.filter { !isNexusCommand($0["command"]?.stringValue ?? "") }
                guard kept.count < handlers.count else {
                    keptGroups.append(group)
                    continue
                }
                removedHere = true
                if !kept.isEmpty {
                    fields[handlersIndex].value = .array(kept)
                    keptGroups.append(.object(fields))
                }
            }
            removedAny = removedAny || removedHere
            if !removedHere || !keptGroups.isEmpty {
                keptEvents.append(.init(key: event.key, value: removedHere ? .array(keptGroups) : event.value))
            }
        }
        guard removedAny else { return (settings, false) }
        if keptEvents.isEmpty {
            root.remove(at: hooksIndex)
        } else {
            root[hooksIndex].value = .object(keptEvents)
        }
        return (.object(root), true)
    }

    private struct Contents {
        var value: JSONValue
        var data: Data?
    }

    private func read() throws(HookSettingsError) -> Contents {
        let data: Data
        do {
            data = try Data(contentsOf: settingsURL)
        } catch CocoaError.fileReadNoSuchFile {
            return Contents(value: .object([]), data: nil)
        } catch {
            throw .fileSystem("Can't read \(settingsURL.path): \(error.localizedDescription)")
        }
        if data.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) {
            return Contents(value: .object([]), data: data)
        }
        do {
            return Contents(value: try JSONValue.parse(data), data: data)
        } catch {
            throw .invalidJSON("\(error.message) at byte \(error.offset)")
        }
    }

    private func write(_ settings: JSONValue, replacing current: Contents) throws(HookSettingsError) {
        // A dotfiles setup often links settings.json into a repo, so write
        // through the link instead of replacing it with a plain file.
        let target = settingsURL.resolvingSymlinksInPath()
        let folder = target.deletingLastPathComponent()
        let manager = FileManager.default
        let keepsNoFinalNewline = current.data.map { !$0.isEmpty && $0.last != UInt8(ascii: "\n") } ?? false
        let text = settings.formatted() + (keepsNoFinalNewline ? "" : "\n")
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = current.data {
                try data.write(to: backupURL, options: .atomic)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
            let permissions = (try? manager.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
            let temporary = folder.appendingPathComponent(".settings.json.nexus-\(UUID().uuidString)")
            try Data(text.utf8).write(to: temporary, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: temporary.path)
            guard rename(temporary.path, target.path) == 0 else {
                let code = errno
                try? manager.removeItem(at: temporary)
                throw POSIXError(POSIXError.Code(rawValue: code) ?? .EIO)
            }
        } catch {
            throw .fileSystem("Can't write \(settingsURL.path): \(error.localizedDescription)")
        }
    }
}
