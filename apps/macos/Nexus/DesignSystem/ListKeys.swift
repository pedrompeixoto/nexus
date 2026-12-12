import Foundation

/// A list action from the keyboard conventions in DESIGN.md.
nonisolated enum ListCommand: Equatable, Sendable {
    case up, down, first, last, open, copy
}

/// Turns key presses in a list into list commands: ↑ ↓ / k j, gg / G,
/// ↵ / l and y. Sequences such as gg must finish within one second.
///
/// These are single-key shortcuts, so only use it while no text field has
/// focus.
nonisolated struct ListKeys: Sendable {
    static let sequenceTimeout: TimeInterval = 1

    private var pendingG: Date?

    enum Key: Equatable, Sendable {
        case upArrow, downArrow, returnKey
        case character(String)
    }

    enum Outcome: Equatable, Sendable {
        case command(ListCommand)
        /// The key started a sequence, such as the first g of gg.
        case pending
        /// Not a list key: let it through.
        case unhandled
    }

    mutating func handle(_ key: Key, at time: Date = Date()) -> Outcome {
        let wasPendingG = pendingG.map { time.timeIntervalSince($0) <= Self.sequenceTimeout } ?? false
        pendingG = nil
        switch key {
        case .upArrow, .character("k"): return .command(.up)
        case .downArrow, .character("j"): return .command(.down)
        case .returnKey, .character("l"): return .command(.open)
        case .character("G"): return .command(.last)
        case .character("y"): return .command(.copy)
        case .character("g"):
            if wasPendingG { return .command(.first) }
            pendingG = time
            return .pending
        default:
            return .unhandled
        }
    }
}
