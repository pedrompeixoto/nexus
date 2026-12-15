import Testing
@testable import Nexus

struct FuzzyMatcherTests {
    @Test func matchesCharactersInOrderIgnoringCase() {
        #expect(FuzzyMatcher.match("cl", in: "Copy Link")?.positions == [0, 5])
        #expect(FuzzyMatcher.match("CL", in: "copy link")?.positions == [0, 5])
    }

    @Test func rejectsTextMissingACharacterOrOutOfOrder() {
        #expect(FuzzyMatcher.match("xyz", in: "Copy Link") == nil)
        #expect(FuzzyMatcher.match("lc", in: "Copy Link") == nil)
        #expect(FuzzyMatcher.match("copy links", in: "Copy Link") == nil)
    }

    @Test func ignoresSpacesInTheQuery() {
        #expect(FuzzyMatcher.match("copy link", in: "CopyLink")?.positions == Array(0 ..< 8))
    }

    @Test func ignoresDiacritics() {
        #expect(FuzzyMatcher.match("cafe", in: "Café menu")?.positions == [0, 1, 2, 3])
    }

    @Test func highlightsWordStartsOverTheFirstOccurrence() {
        #expect(FuzzyMatcher.match("ss", in: "session store")?.positions == [0, 8])
    }

    @Test func highlightsAConsecutiveRunAtAWordStart() {
        #expect(FuzzyMatcher.match("api", in: "acme/platform-api")?.positions == [14, 15, 16])
    }

    @Test func findsANumberAfterTheHash() {
        #expect(FuzzyMatcher.match("418", in: "acme/platform-api#418")?.positions == [18, 19, 20])
    }

    @Test func ranksWordStartsAboveMidWordMatches() throws {
        let wordStarts = try #require(FuzzyMatcher.match("cl", in: "Copy Link"))
        let midWord = try #require(FuzzyMatcher.match("cl", in: "Uncle"))
        #expect(wordStarts.score > midWord.score)
    }

    @Test func ranksAPrefixAboveTheSameWordLater() throws {
        let prefix = try #require(FuzzyMatcher.match("ref", in: "Refresh"))
        let later = try #require(FuzzyMatcher.match("ref", in: "Pull refresh"))
        #expect(prefix.score > later.score)
    }

    @Test func ranksConsecutiveAboveScattered() throws {
        let consecutive = try #require(FuzzyMatcher.match("set", in: "Settings"))
        let scattered = try #require(FuzzyMatcher.match("set", in: "Sketch the screen"))
        #expect(consecutive.score > scattered.score)
    }

    @Test func emptyQueryMatchesWithNoHighlights() {
        #expect(FuzzyMatcher.match("  ", in: "Anything") == FuzzyMatch(score: 0, positions: []))
    }
}
