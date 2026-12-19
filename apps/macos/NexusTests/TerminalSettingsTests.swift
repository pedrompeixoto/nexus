import Foundation
import Testing
@testable import Nexus

@MainActor struct TerminalSettingsTests {
    @Test func startsWithTerminalAndOffersWhatsInstalled() {
        #expect(TerminalSettings.fake().current == .terminal)
        #expect(TerminalSettings.fake(installed: []).installed == [.terminal])
        #expect(TerminalSettings.fake(installed: [.ghostty]).installed == [.terminal, .ghostty])
    }

    @Test func keepsTheChoiceForTheNextLaunch() {
        let store = MemoryStore()
        TerminalSettings.fake(installed: [.ghostty], store: store).current = .ghostty
        #expect(TerminalSettings.fake(installed: [.ghostty], store: store).current == .ghostty)
    }

    @Test func usesTerminalWhileTheChosenOneIsGone() {
        var installed = [TerminalApp.ghostty]
        let settings = TerminalSettings(store: MemoryStore(), isInstalled: { installed.contains($0) })
        settings.current = .ghostty
        installed = []
        settings.refresh()
        #expect(settings.current == .terminal)
        installed = [.ghostty]
        settings.refresh()
        #expect(settings.current == .ghostty)
    }

    /// Saved before there was a choice, when every session opened in Terminal.
    @Test func olderBabysittersAreInTerminal() throws {
        let saved = BabysitFixtures.babysitter(.watching, of: ReviewFixtures.pullRequest)
        let json = try JSONEncoder().encode(saved)
        #expect(!String(decoding: json, as: UTF8.self).contains("terminal"))
        let loaded = try JSONDecoder().decode(Babysitter.self, from: json)
        #expect(BabysitFixtures.model(showing: [loaded]).terminal(of: loaded.id) == .terminal)
    }
}
