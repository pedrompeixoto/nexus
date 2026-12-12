import Foundation

nonisolated struct FuzzyMatch: Equatable, Sendable {
    let score: Int
    /// Offsets of the matched characters in the text, counted in `Character`s.
    let positions: [Int]
}

nonisolated struct FuzzyText: Sendable {
    let text: String
    fileprivate let folded: [String]
    fileprivate let bonuses: [Int]

    init(_ text: String) {
        let characters = Array(text)
        self.text = text
        folded = characters.map(FuzzyMatcher.fold)
        bonuses = characters.indices.map { FuzzyMatcher.bonus(at: $0, in: characters) }
    }
}

/// Scores a query against text the way fzy does: every query character must
/// appear in order, and the best alignment favors matches at word starts and
/// runs of consecutive characters over scattered ones.
nonisolated enum FuzzyMatcher {
    static let matchScore = 16
    static let startBonus = 32
    static let wordStartBonus = 24
    static let camelCaseBonus = 16
    static let consecutiveBonus = 16
    static let gapPenalty = 1
    static let leadingPenalty = 1

    static let separators: Set<Character> = [" ", "/", "-", "_", "#", ".", ":", "(", "[", "@"]

    static func match(_ query: String, in text: String) -> FuzzyMatch? {
        match(needle(query), in: FuzzyText(text))
    }

    static func needle(_ query: String) -> [String] {
        query.filter { !$0.isWhitespace }.map(fold)
    }

    static func match(_ needle: [String], in text: FuzzyText) -> FuzzyMatch? {
        guard !needle.isEmpty else { return FuzzyMatch(score: 0, positions: []) }
        let haystack = text.folded
        guard isSubsequence(needle, of: haystack) else { return nil }

        let n = needle.count, m = haystack.count
        let none = Int.min / 2
        var scores = Array(repeating: none, count: n * m)
        var previous = Array(repeating: -1, count: n * m)

        for i in 0 ..< n {
            // The best of scores[i - 1][k] + gapPenalty * k over k <= j - 2, so
            // a gapped predecessor costs gapPenalty per skipped character.
            var bestGapped = none
            var bestGappedIndex = -1
            for j in i ..< m {
                if i > 0, j >= 2, scores[(i - 1) * m + j - 2] > none {
                    let candidate = scores[(i - 1) * m + j - 2] + gapPenalty * (j - 2)
                    if candidate > bestGapped {
                        bestGapped = candidate
                        bestGappedIndex = j - 2
                    }
                }
                guard haystack[j] == needle[i] else { continue }
                let gain = matchScore + text.bonuses[j]
                if i == 0 {
                    scores[j] = gain - leadingPenalty * j
                    continue
                }
                var best = none
                var from = -1
                if scores[(i - 1) * m + j - 1] > none {
                    best = scores[(i - 1) * m + j - 1] + consecutiveBonus
                    from = j - 1
                }
                if bestGappedIndex >= 0, bestGapped - gapPenalty * (j - 1) > best {
                    best = bestGapped - gapPenalty * (j - 1)
                    from = bestGappedIndex
                }
                guard from >= 0 else { continue }
                scores[i * m + j] = best + gain
                previous[i * m + j] = from
            }
        }

        let last = (n - 1) * m
        guard let end = (n - 1 ..< m).max(by: { scores[last + $0] < scores[last + $1] }),
              scores[last + end] > none
        else { return nil }
        var positions = Array(repeating: 0, count: n)
        var j = end
        for i in stride(from: n - 1, through: 0, by: -1) {
            positions[i] = j
            j = previous[i * m + j]
        }
        return FuzzyMatch(score: scores[last + end], positions: positions)
    }

    fileprivate static func fold(_ character: Character) -> String {
        String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    fileprivate static func bonus(at index: Int, in characters: [Character]) -> Int {
        guard index > 0 else { return startBonus }
        let previous = characters[index - 1], current = characters[index]
        if separators.contains(previous) { return wordStartBonus }
        if previous.isLowercase, current.isUppercase { return camelCaseBonus }
        if !previous.isNumber, current.isNumber { return wordStartBonus }
        return 0
    }

    private static func isSubsequence(_ needle: [String], of haystack: [String]) -> Bool {
        var index = needle.startIndex
        for character in haystack where character == needle[index] {
            index += 1
            if index == needle.endIndex { return true }
        }
        return false
    }
}
