import Foundation
import Testing
@testable import Nexus

@MainActor
struct DotfilesPaletteTests {
    private typealias F = DotfilesFixture

    private func makeModel(shell: any StreamingProcessRunning = FakeShell(), url: String = F.url) -> DotfilesModel {
        let settings = DotfilesSettings(store: MemoryStore(), home: F.home)
        settings.repositoryURL = url
        let setup = DotfilesSetup(runner: shell, fileSystem: FakeFileSystem(F.scriptPresent), environment: ["SHELL": "/bin/zsh"], accountShell: nil)
        return DotfilesModel(settings: settings, setup: setup, store: MemoryStore())
    }

    private func catalog(_ model: DotfilesModel, screen: SidebarItem, copied: Log = Log()) -> PaletteCatalog {
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        registry.register(DotfilesPalette.source(model) { copied.add($0) })
        return registry.catalog(currentScreen: screen, navigate: { _ in })
    }

    @Test func setUpShowsOnTheDotfilesScreenWithItsShortcut() {
        let actions = catalog(makeModel(), screen: .dotfiles).actions
        #expect(actions.map(\.title) == ["Set Up Dotfiles"])
        #expect(actions.first?.shortcut == "⌘↵")
        #expect(catalog(makeModel(), screen: .pullRequests).actions.isEmpty)
        #expect(catalog(makeModel(), screen: .pullRequests).screens.map(\.title).contains("Dotfiles"))
    }

    @Test func setUpRunsTheSetup() async throws {
        let shell = FakeShell()
        let model = makeModel(shell: shell)
        catalog(model, screen: .dotfiles).actions.first?.perform()
        for _ in 0 ..< 400 where model.lastRun == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(model.lastRun?.outcome == .succeeded)
        #expect(shell.commands.count == 2)
    }

    @Test func setUpIsMissingWhenItCantRun() async throws {
        #expect(catalog(makeModel(url: ""), screen: .dotfiles).actions.isEmpty)

        let shell = GatedShell()
        let model = makeModel(shell: shell)
        model.start()
        for _ in 0 ..< 400 where !model.isRunning {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!catalog(model, screen: .dotfiles).actions.map(\.title).contains("Set Up Dotfiles"))
        shell.release()
        for _ in 0 ..< 400 where model.isRunning {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func copyOutputCopiesTheLog() async {
        let model = makeModel(shell: FakeShell(["exec /bin/zsh ./install.sh": .init(output: "Linking zshrc\n")]))
        await model.run()
        let copied = Log()
        let actions = catalog(model, screen: .dotfiles, copied: copied).actions
        #expect(actions.map(\.title) == ["Set Up Dotfiles", "Copy Output"])
        actions.last?.perform()
        #expect(copied.entries == [model.log.text])
        #expect(copied.entries.first?.hasSuffix("Linking zshrc") == true)
    }
}
