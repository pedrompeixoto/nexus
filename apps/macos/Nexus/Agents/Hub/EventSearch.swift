import Foundation

/// Finds the events that have every word of a search in their name, their
/// session's name or any attribute, whatever its case and accents.
nonisolated struct EventSearch: Sendable {
    private let words: [[UInt8]]

    init(_ search: String) {
        words = search.split(separator: " ").map { Self.folded(String($0)) }
    }

    /// `sessionName` gives a session's name by its `AgentSession` key.
    func filter(_ events: some Sequence<TelemetryEvent>, sessionName: (String) -> String?) -> [TelemetryEvent] {
        guard !words.isEmpty else { return Array(events) }
        var names: [String: [UInt8]] = [:]
        return events.filter { event in
            let key = event.sessionKey
            let name = names[key] ?? Self.folded(sessionName(key) ?? "")
            names[key] = name
            let text = event.searchText ?? Self.text(event)
            return words.allSatisfy { Self.contains($0, in: text) || Self.contains($0, in: name) }
        }
    }

    /// Everything that a search looks through, ready to compare byte by byte.
    /// Folding thousands of events for each key took far longer than finding a word.
    static func text(_ event: TelemetryEvent) -> [UInt8] {
        // No word has a zero in it, so none is found across two of them.
        folded(([event.name, event.title] + event.attributes.flatMap { [$0.key, $0.value.text] }).joined(separator: "\0"))
    }

    private static func folded(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).utf8)
    }

    private static func contains(_ word: [UInt8], in text: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in
            word.withUnsafeBytes { word in
                guard let start = text.baseAddress, let wordStart = word.baseAddress else { return false }
                return memmem(start, text.count, wordStart, word.count) != nil
            }
        }
    }
}
