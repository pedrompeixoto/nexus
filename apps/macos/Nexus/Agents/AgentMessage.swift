import Foundation

/// A message from the hook helper: the source's name, a newline, then the
/// agent CLI's own JSON payload. Anything on the socket is untrusted, so
/// every field is checked and capped before it reaches the model.
nonisolated enum AgentMessage {
    static let maxPayloadBytes = 1 << 20
    static let maxSourceBytes = 32
    static var maxBytes: Int { maxSourceBytes + 1 + maxPayloadBytes }

    enum Failure: Error, Equatable {
        case tooLarge, missingSource, unknownSource, malformed
    }

    static func decode(_ data: Data, receivedAt: Date) throws(Failure) -> AgentEvent? {
        guard data.count <= maxBytes else { throw .tooLarge }
        guard let newline = data.prefix(maxSourceBytes + 1).firstIndex(of: UInt8(ascii: "\n")) else { throw .missingSource }
        guard let name = String(data: data[data.startIndex ..< newline], encoding: .utf8),
              let source = AgentSource(rawValue: name)
        else { throw .unknownSource }
        let payload = data[data.index(after: newline)...]
        guard payload.count <= maxPayloadBytes else { throw .tooLarge }
        switch source {
        case .claudeCode:
            do {
                return try ClaudeCodeAdapter.event(from: Data(payload), at: receivedAt)
            } catch {
                throw .malformed
            }
        }
    }

    static func isValidID(_ id: String) -> Bool {
        (1 ... 128).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                 UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"),
                 UInt8(ascii: "."), UInt8(ascii: ":"):
                true
            default:
                false
            }
        }
    }

    static func validPath(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/"), path.utf8.count <= 4096, !path.contains("\0") else { return nil }
        return path
    }

    /// One line, at most `limit` characters, for text shown in a row.
    static func line(_ text: String?, limit: Int = 200) -> String? {
        guard let text else { return nil }
        let flat = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !flat.isEmpty else { return nil }
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
}
