import Foundation

/// The environment variables in Claude Code's settings that make it send its
/// telemetry to Nexus (https://code.claude.com/docs/en/monitoring-usage).
nonisolated struct ClaudeCodeTelemetry: Equatable, Sendable {
    static let enableKey = "CLAUDE_CODE_ENABLE_TELEMETRY"
    static let endpointKey = "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"

    var port: UInt16 = TelemetryReceiver.defaultPort

    var variables: [(key: String, value: String)] {
        [
            (Self.enableKey, "1"),
            ("OTEL_LOGS_EXPORTER", "otlp"),
            ("OTEL_EXPORTER_OTLP_LOGS_PROTOCOL", "http/json"),
            (Self.endpointKey, "http://127.0.0.1:\(port)\(TelemetryReceiver.path)"),
            ("OTEL_LOGS_EXPORT_INTERVAL", "1000"),
            ("OTEL_LOG_USER_PROMPTS", "1"),
            ("OTEL_LOG_TOOL_DETAILS", "1"),
        ]
    }

    /// Telemetry settings that aren't Nexus's. With one of them there, Nexus
    /// leaves telemetry alone: its variables would take the user's logs away
    /// from their collector, or send their prompts there.
    func conflict(in settings: JSONValue) -> String? {
        guard case let .object(members) = settings["env"] else { return nil }
        let ours = Dictionary(uniqueKeysWithValues: variables)
        return members.first { member in
            guard member.key.hasPrefix("OTEL_") || member.key == Self.enableKey else { return false }
            guard let value = ours[member.key] else { return true }
            return member.value.stringValue != value
        }?.key
    }

    func isSet(in settings: JSONValue) -> Bool {
        variables.allSatisfy { settings["env"]?[$0.key]?.stringValue == $0.value }
    }

    func adding(to settings: JSONValue) throws(HookSettingsError) -> JSONValue {
        guard conflict(in: settings) == nil else { return settings }
        guard case var .object(root) = settings else { throw .unexpectedShape("a top level that isn't an object") }
        var env: [JSONValue.Member] = []
        let index = root.lastIndex { $0.key == "env" }
        if let index {
            guard case let .object(existing) = root[index].value else { throw .unexpectedShape("\"env\" that isn't an object") }
            env = existing
        }
        for variable in variables where !env.contains(where: { $0.key == variable.key }) {
            env.append(.init(key: variable.key, value: .string(variable.value)))
        }
        if let index {
            root[index].value = .object(env)
        } else {
            root.append(.init(key: "env", value: .object(env)))
        }
        return .object(root)
    }

    /// Takes the variables out if they're Nexus's, which its address tells.
    func removing(from settings: JSONValue) -> (JSONValue, removed: Bool) {
        let ours = Dictionary(uniqueKeysWithValues: variables)
        guard case var .object(root) = settings, let index = root.lastIndex(where: { $0.key == "env" }),
              case let .object(env) = root[index].value,
              env.contains(where: { $0.key == Self.endpointKey && $0.value.stringValue == ours[Self.endpointKey] })
        else { return (settings, false) }
        var kept = env.filter { ours[$0.key] == nil || $0.value.stringValue != ours[$0.key] }
        // The user's own telemetry, added since, still needs it on.
        if kept.contains(where: { $0.key.hasPrefix("OTEL_") }), let enable = env.first(where: { $0.key == Self.enableKey }) {
            kept.append(enable)
        }
        if kept.isEmpty {
            root.remove(at: index)
        } else {
            root[index].value = .object(kept)
        }
        return (.object(root), true)
    }

    var preview: JSONValue {
        .object([.init(key: "env", value: .object(variables.map { .init(key: $0.key, value: .string($0.value)) }))])
    }
}
