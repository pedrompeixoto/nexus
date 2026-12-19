import Foundation

/// Reads OTLP/HTTP log exports in JSON (https://opentelemetry.io/docs/specs/otlp).
/// Like anything that reaches the app from outside, they're checked and capped.
nonisolated enum OTLPLogs {
    static let maxTextLength = 20_000
    static let maxAttributes = 200

    /// Claude Code adds these to every event. Nexus has no use for who the
    /// user is, so it never keeps them.
    static func isAccountDetail(_ key: String) -> Bool {
        key.hasPrefix("user.") || key.hasPrefix("organization.")
    }

    static func events(from data: Data, receivedAt: Date) throws -> [TelemetryEvent] {
        let export = try JSONDecoder().decode(Export.self, from: data)
        return export.resourceLogs.flatMap(\.scopeLogs).flatMap(\.logRecords).compactMap { event($0, receivedAt: receivedAt) }
    }

    private static func event(_ record: Record, receivedAt: Date) -> TelemetryEvent? {
        let prefix = "claude_code."
        guard case let .text(body) = record.body?.value, body.hasPrefix(prefix) else { return nil }
        var attributes: [String: TelemetryValue] = [:]
        for attribute in record.attributes.prefix(maxAttributes) where !isAccountDetail(attribute.key) {
            guard let value = attribute.value?.value else { continue }
            if case let .text(text) = value, text.count > maxTextLength {
                attributes[attribute.key] = .text(text.prefix(maxTextLength) + "…")
            } else {
                attributes[attribute.key] = value
            }
        }
        guard let sessionID = attributes["session.id"]?.text, AgentMessage.isValidID(sessionID) else { return nil }
        return TelemetryEvent(
            source: .claudeCode,
            name: String(body.dropFirst(prefix.count).prefix(100)),
            time: time(of: record, attributes) ?? receivedAt,
            sessionID: sessionID,
            agentID: attributes["agent_id"]?.text.nonEmpty.flatMap { AgentMessage.isValidID($0) ? $0 : nil },
            attributes: attributes
        )
    }

    private static func time(of record: Record, _ attributes: [String: TelemetryValue]) -> Date? {
        if let text = attributes["event.timestamp"]?.text,
           let date = try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
            return date
        }
        guard let nanoseconds = record.timeUnixNano?.value.number, nanoseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: nanoseconds / 1e9)
    }

    private struct Export: Decodable {
        var resourceLogs: [ResourceLogs]
    }

    private struct ResourceLogs: Decodable {
        @Default var scopeLogs: [ScopeLogs]
    }

    private struct ScopeLogs: Decodable {
        @Default var logRecords: [Record]
    }

    private struct Record: Decodable {
        var timeUnixNano: Scalar?
        var body: AnyValue?
        @Default var attributes: [Attribute]
    }

    private struct Attribute: Decodable {
        var key: String
        var value: AnyValue?
    }

    /// Protobuf's JSON writes 64-bit integers as text, but some exporters don't.
    private struct Scalar: Decodable {
        var value: TelemetryValue

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let bool = try? container.decode(Bool.self) {
                value = .bool(bool)
            } else if let number = try? container.decode(Double.self) {
                value = .number(number)
            } else {
                value = .text(try container.decode(String.self))
            }
        }
    }

    /// Lists and objects become their JSON, since they're only ever shown.
    private struct AnyValue: Decodable {
        var value: TelemetryValue?

        enum CodingKeys: String, CodingKey {
            case stringValue, intValue, doubleValue, boolValue, arrayValue, kvlistValue
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try values.decodeIfPresent(String.self, forKey: .stringValue) {
                value = .text(text)
            } else if let bool = try values.decodeIfPresent(Bool.self, forKey: .boolValue) {
                value = .bool(bool)
            } else if let number = try values.decodeIfPresent(Scalar.self, forKey: .intValue) ?? values.decodeIfPresent(Scalar.self, forKey: .doubleValue) {
                value = number.value.number.map(TelemetryValue.number)
            } else if let list = try values.decodeIfPresent(List.self, forKey: .arrayValue) {
                value = .text("[" + list.values.map { $0.value?.text ?? "null" }.joined(separator: ", ") + "]")
            } else if let object = try values.decodeIfPresent(Object.self, forKey: .kvlistValue) {
                value = .text("{" + object.values.map { "\($0.key): \($0.value?.value?.text ?? "null")" }.joined(separator: ", ") + "}")
            }
        }
    }

    private struct List: Decodable {
        @Default var values: [AnyValue]
    }

    private struct Object: Decodable {
        @Default var values: [Attribute]
    }

    /// Protobuf's JSON leaves out empty lists.
    @propertyWrapper
    fileprivate struct Default<Element: Decodable>: Decodable {
        var wrappedValue: [Element]

        init(wrappedValue: [Element]) { self.wrappedValue = wrappedValue }

        init(from decoder: any Decoder) throws {
            wrappedValue = try [Element](from: decoder)
        }
    }
}

private nonisolated extension KeyedDecodingContainer {
    func decode<Element>(_ type: OTLPLogs.Default<Element>.Type, forKey key: Key) throws -> OTLPLogs.Default<Element> {
        try decodeIfPresent(type, forKey: key) ?? OTLPLogs.Default(wrappedValue: [])
    }
}

private nonisolated extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
