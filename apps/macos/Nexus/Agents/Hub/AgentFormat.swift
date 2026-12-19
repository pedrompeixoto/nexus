import Foundation

nonisolated enum AgentFormat {
    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0 ... 1)))
    }

    /// Claude Code reports its cost in US dollars.
    static func cost(_ dollars: Double) -> String {
        "$" + dollars.formatted(.number.precision(.fractionLength(dollars > 0 && dollars < 0.01 ? 4 : 2)))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) ms" }
        if seconds < 60 { return seconds.formatted(.number.precision(.fractionLength(1))) + " s" }
        return clock(seconds)
    }

    /// Such as 0:33 or 1:02:33.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        let tail = rest < 10 ? "0\(rest)" : "\(rest)"
        return hours > 0 ? "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(tail)" : "\(minutes):\(tail)"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        return seconds < 3600 ? "\(seconds / 60)m ago" : "\(seconds / 3600)h ago"
    }
}
