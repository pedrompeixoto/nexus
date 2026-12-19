import Foundation
import Testing
@testable import Nexus

@MainActor
struct DotfilesSettingsTests {
    private let home = URL(fileURLWithPath: "/Users/test")

    @Test func startsEmptyWithTheDefaultFolderAndScript() {
        let settings = DotfilesSettings(store: MemoryStore(), home: home)
        #expect(settings.repositoryURL == "")
        #expect(settings.folder == "~/dotfiles")
        #expect(settings.setupScript == "install.sh")
        #expect(settings.config == nil)
    }

    @Test func keepsChangesForTheNextLaunch() {
        let store = MemoryStore()
        let settings = DotfilesSettings(store: store, home: home)
        settings.repositoryURL = "https://github.com/you/dotfiles.git"
        settings.folder = "~/code/dotfiles"
        settings.setupScript = "script/bootstrap"
        let relaunched = DotfilesSettings(store: store, home: home)
        #expect(relaunched.repositoryURL == "https://github.com/you/dotfiles.git")
        #expect(relaunched.folder == "~/code/dotfiles")
        #expect(relaunched.setupScript == "script/bootstrap")
        #expect(relaunched.config == DotfilesConfig(
            repositoryURL: "https://github.com/you/dotfiles.git",
            folder: URL(fileURLWithPath: "/Users/test/code/dotfiles"),
            setupScript: "script/bootstrap",
            home: home
        ))
    }

    @Test func choosingAFolderInHomeKeepsTheTilde() {
        let settings = DotfilesSettings(store: MemoryStore(), home: home)
        settings.useFolder(URL(fileURLWithPath: "/Users/test/src/dotfiles"))
        #expect(settings.folder == "~/src/dotfiles")
        settings.useFolder(URL(fileURLWithPath: "/opt/dotfiles"))
        #expect(settings.folder == "/opt/dotfiles")
    }

    @Test(arguments: [
        "git@github.com:you/dotfiles.git",
        "github.com:you/dotfiles",
        "ssh://git@github.com:22/you/dotfiles.git",
        "https://github.com/you/dotfiles.git",
        "https://gitlab.example.com/group/sub/dotfiles",
        "file:///srv/git/dotfiles.git",
        "/srv/git/dotfiles.git",
    ])
    func acceptsSSHHTTPSAndLocalURLs(url: String) {
        #expect(DotfilesValidation.repositoryURLProblem(url) == nil)
    }

    @Test func explainsHowToFixAMissingOrInvalidURL() {
        #expect(DotfilesValidation.repositoryURLProblem("  ")?.contains("Enter the repository's SSH or HTTPS URL") == true)
        #expect(DotfilesValidation.repositoryURLProblem("git@github.com:you/my dotfiles") == "Remove the spaces from the URL.")
        #expect(DotfilesValidation.repositoryURLProblem("dotfiles")?.hasPrefix("Use an SSH or HTTPS URL") == true)
        #expect(DotfilesValidation.repositoryURLProblem("ftp://example.com/dotfiles")?.hasPrefix("Use an SSH or HTTPS URL") == true)
        #expect(DotfilesValidation.repositoryURLProblem("https://")?.hasPrefix("Use an SSH or HTTPS URL") == true)
    }

    @Test func validatesTheFolder() {
        #expect(DotfilesValidation.folderProblem("~/dotfiles") == nil)
        #expect(DotfilesValidation.folderProblem("/opt/dotfiles") == nil)
        #expect(DotfilesValidation.folderProblem("") == "Enter a folder, such as ~/dotfiles.")
        #expect(DotfilesValidation.folderProblem("dotfiles")?.hasPrefix("Use a full path") == true)
        #expect(DotfilesValidation.folderProblem("~someone/dotfiles")?.hasPrefix("Use a full path") == true)
    }

    @Test func validatesTheScriptAsAPathInsideTheRepo() {
        #expect(DotfilesValidation.setupScriptProblem("install.sh") == nil)
        #expect(DotfilesValidation.setupScriptProblem("script/setup") == nil)
        #expect(DotfilesValidation.setupScriptProblem("")?.hasPrefix("Enter the script's path") == true)
        #expect(DotfilesValidation.setupScriptProblem("/usr/local/bin/setup")?.hasPrefix("Use a path inside the repository") == true)
        #expect(DotfilesValidation.setupScriptProblem("~/install.sh")?.hasPrefix("Use a path inside the repository") == true)
        #expect(DotfilesValidation.setupScriptProblem("../install.sh") == "Use a path inside the repository, without \"..\".")
        #expect(DotfilesValidation.setupScriptProblem("script/") == "Use the path of a file, not a folder.")
    }

    @Test func expandsTheTilde() {
        #expect(DotfilesValidation.expand("~", home: home).path == "/Users/test")
        #expect(DotfilesValidation.expand("~/dotfiles/", home: home).path == "/Users/test/dotfiles")
        #expect(DotfilesValidation.expand("/opt/../srv/dotfiles", home: home).path == "/srv/dotfiles")
    }
}

struct GitRemoteTests {
    @Test func sameRepoInDifferentSpellingsMatches() {
        let spellings = [
            "git@github.com:you/dotfiles.git",
            "git@GitHub.com:you/dotfiles",
            "ssh://git@github.com/you/dotfiles.git",
            "https://github.com/you/dotfiles.git",
            "https://github.com/you/dotfiles/",
        ]
        for spelling in spellings {
            #expect(GitRemote.matches(spelling, "git@github.com:you/dotfiles.git"), "\(spelling)")
        }
    }

    @Test func differentReposDontMatch() {
        #expect(!GitRemote.matches("git@github.com:you/dotfiles.git", "git@github.com:you/other.git"))
        #expect(!GitRemote.matches("git@github.com:you/dotfiles.git", "git@gitlab.com:you/dotfiles.git"))
        #expect(!GitRemote.matches("git@github.com:you/dotfiles.git", "git@github.com:someone/dotfiles.git"))
    }

    @Test func localPathsMatchTheirFileURL() {
        #expect(GitRemote.matches("/srv/git/dotfiles.git", "file:///srv/git/dotfiles.git"))
        #expect(GitRemote.matches("/srv/git/dotfiles.git/", "/srv/git/dotfiles"))
    }
}

struct DotfilesLogTests {
    @Test func aLongLineInManyPiecesStaysFast() {
        let pieces = 16_000
        for piece in ["........", "\u{1B}[32m........\u{1B}[0m"] {
            var log = DotfilesLog()
            let time = ContinuousClock().measure {
                for _ in 0 ..< pieces { log.appendOutput(Data(piece.utf8)) }
            }
            // It took 26 s when each piece went through the whole line again.
            #expect(time < .seconds(3))
            #expect(log.text == String(repeating: ".", count: 8 * pieces))
            #expect(log.lines.allSatisfy { $0.text.count <= DotfilesLog.maxLineLength })
        }
    }

    @Test func aLongLineGoesOnInTheNextOneButCopiesAsOne() {
        var log = DotfilesLog()
        let long = String(repeating: "é", count: DotfilesLog.maxLineLength + 5)
        log.appendOutput(Data("before\n\(long)\nafter\n".utf8))
        #expect(log.lines.map(\.text.count) == [6, DotfilesLog.maxLineLength, 5, 5])
        #expect(log.lines.map(\.continuesLine) == [false, false, true, false])
        #expect(log.text == "before\n\(long)\nafter")
    }

    @Test func keepsTheNewestLinesAndSaysHowManyItLeftOut() {
        var log = DotfilesLog()
        let count = DotfilesLog.maxLines * 2
        for number in 1 ... count { log.appendOutput(Data("line \(number)\n".utf8)) }
        #expect(log.lines.count <= DotfilesLog.maxLines + DotfilesLog.maxLines / 10)
        #expect(log.lines.count + log.droppedLines == count)
        #expect(log.lines.last?.text == "line \(count)")
        #expect(Set(log.lines.map(\.id)).count == log.lines.count)
        #expect(log.text.hasPrefix("The first \(log.droppedLines.formatted()) lines were left out.\nline \(log.droppedLines + 1)\n"))
    }

    @Test func showsAnEscapeSequenceThatNeverEnds() {
        var log = DotfilesLog()
        log.appendOutput(Data("ok\u{1B}[3".utf8))
        #expect(log.lines.map(\.text) == ["ok"])
        log.appendOutput(Data("\nnext".utf8))
        #expect(log.lines.map(\.text) == ["ok\u{1B}[3", "next"])
    }

    @Test func splitsOutputIntoLinesAcrossChunks() {
        var log = DotfilesLog()
        log.appendCommand("git fetch")
        log.appendOutput(Data("Fetching or".utf8))
        log.appendOutput(Data("igin\n\nDone\n".utf8))
        #expect(log.lines.map(\.text) == ["git fetch", "Fetching origin", "", "Done"])
        #expect(log.lines.map(\.kind) == [.command, .output, .output, .output])
        #expect(log.text == "$ git fetch\nFetching origin\n\nDone")
    }

    @Test func keepsACharacterSplitBetweenChunks() {
        var log = DotfilesLog()
        let bytes = Array("Linked ✓\n".utf8)
        let split = bytes.firstIndex(of: 0xE2)! + 1
        log.appendOutput(Data(bytes[..<split]))
        log.appendOutput(Data(bytes[split...]))
        #expect(log.lines.map(\.text) == ["Linked ✓"])
    }

    @Test func showsCarriageReturnRedrawsAsLines() {
        var log = DotfilesLog()
        log.appendOutput(Data("10%\r50%\r100%\r\n".utf8))
        #expect(log.lines.map(\.text) == ["10%", "50%", "100%"])
    }

    @Test func removesColorEscapes() {
        var log = DotfilesLog()
        log.appendOutput(Data("\u{1B}[1;32mok\u{1B}[0".utf8))
        log.appendOutput(Data("m done\n".utf8))
        #expect(log.lines.map(\.text) == ["ok done"])
    }

    @Test func outputAfterACommandStartsANewLine() {
        var log = DotfilesLog()
        log.appendOutput(Data("no newline".utf8))
        log.appendCommand("git status --porcelain")
        log.appendOutput(Data("clean".utf8))
        #expect(log.lines.map(\.text) == ["no newline", "git status --porcelain", "clean"])
    }
}

@MainActor
struct DotfilesModelTests {
    private typealias F = DotfilesFixture

    private func makeModel(
        shell: any StreamingProcessRunning,
        files: [String: DotfilesItem] = F.scriptPresent,
        url: String = F.url,
        store: MemoryStore = MemoryStore(),
        now: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> DotfilesModel {
        let settings = DotfilesSettings(store: MemoryStore(), home: F.home)
        settings.repositoryURL = url
        let setup = DotfilesSetup(runner: shell, fileSystem: FakeFileSystem(files), environment: ["SHELL": "/bin/zsh"], accountShell: nil)
        return DotfilesModel(settings: settings, setup: setup, store: store, now: { now })
    }

    @Test func doesNotRunWithoutARepositoryURL() async {
        let shell = FakeShell()
        let model = makeModel(shell: shell, url: "")
        #expect(!model.canRun)
        await model.run()
        #expect(shell.recordedCalls.isEmpty)
        #expect(model.lastRun == nil)
        #expect(model.steps.isEmpty)
    }

    @Test func successMarksEveryStepDoneAndKeepsTheLog() async {
        let shell = FakeShell(["exec /bin/zsh ./install.sh": .init(output: "Linking zshrc\n")])
        let model = makeModel(shell: shell)
        await model.run()
        #expect(model.steps == [.check: .done, .sync: .done, .script: .done])
        #expect(model.syncMode == .clone)
        #expect(model.lastRun == DotfilesRun(finishedAt: Date(timeIntervalSince1970: 1_800_000_000), outcome: .succeeded, syncMode: .clone))
        #expect(model.log.text == "$ git clone -- git@github.com:you/dotfiles.git ~/dotfiles\n$ /bin/zsh ./install.sh\nLinking zshrc")
        #expect(!model.isRunning)
        #expect(model.canRun)
    }

    @Test func failureMarksTheFailedStepAndSkipsTheRest() async {
        let shell = FakeShell(F.replies(["git status --porcelain": .init(output: " M zshrc\n")]))
        let model = makeModel(shell: shell, files: F.repoPresent)
        await model.run()
        #expect(model.steps == [.check: .failed, .sync: .notRun, .script: .notRun])
        #expect(model.lastRun?.outcome == .failed(.check, .uncommittedChanges(count: 1)))
    }

    @Test func failedScriptKeepsItsExitStatus() async {
        let shell = FakeShell(F.replies(["exec /bin/zsh ./install.sh": .init(exitCode: 2, output: "oops\n")]))
        let model = makeModel(shell: shell, files: F.repoPresent)
        await model.run()
        #expect(model.steps == [.check: .done, .sync: .done, .script: .failed])
        #expect(model.lastRun?.outcome == .failed(.script, .scriptFailed(exitCode: 2)))
        #expect(model.log.lines.last?.text == "oops")
    }

    @Test func lastRunIsKeptForTheNextLaunch() async {
        let store = MemoryStore()
        let model = makeModel(shell: FakeShell(["exec /bin/zsh ./install.sh": .init(exitCode: 1)]), store: store)
        await model.run()
        let relaunched = DotfilesModel(settings: model.settings, store: store)
        #expect(relaunched.lastRun == model.lastRun)
        #expect(relaunched.lastRun?.outcome == .failed(.script, .scriptFailed(exitCode: 1)))
        #expect(relaunched.steps.isEmpty)
        #expect(relaunched.log.isEmpty)
    }

    @Test func cantStartASecondRunWhileOneIsRunning() async throws {
        let shell = GatedShell()
        let model = makeModel(shell: shell)
        model.start()
        try await waitUntil { model.isRunning && model.steps[.sync] == .running }
        #expect(!model.canRun)
        try await waitUntil { model.log.lines.contains { $0.text == "working" } }

        model.start()
        await model.run()
        #expect(shell.callCount == 1)

        shell.release()
        try await waitUntil { !model.isRunning }
        #expect(model.canRun)
        #expect(model.lastRun?.outcome == .succeeded)
    }

    @Test func nextRunClearsTheOutput() async {
        let shell = FakeShell(["exec /bin/zsh ./install.sh": .init(output: "first\n")])
        let model = makeModel(shell: shell)
        await model.run()
        let firstRunLines = model.log.lines.count
        await model.run()
        #expect(model.log.lines.count == firstRunLines)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 400 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }
}

@MainActor
struct DotfilesResultPresentationTests {
    private let config = DotfilesFixture.config

    private func presentation(_ outcome: DotfilesOutcome, mode: DotfilesSyncMode? = .pull) -> DotfilesResultPresentation {
        DotfilesResultPresentation(run: DotfilesRun(finishedAt: Date(), outcome: outcome, syncMode: mode), config: config)
    }

    @Test func successSaysWhatHappened() {
        let pulled = presentation(.succeeded)
        #expect(pulled.tone == .success)
        #expect(pulled.message == "Pulled the latest changes into ~/dotfiles and ran install.sh.")
        #expect(presentation(.succeeded, mode: .clone).message == "Cloned the repository into ~/dotfiles and ran install.sh.")
    }

    @Test func failureNamesTheStepAndExitStatus() {
        let failed = presentation(.failed(.script, .scriptFailed(exitCode: 3)))
        #expect(failed.tone == .error)
        #expect(failed.title == "install.sh failed")
        #expect(failed.summary == "Run the setup script: failed with exit status 3")

        let clone = presentation(.failed(.sync, .cloneFailed(exitCode: 128)), mode: .clone)
        #expect(clone.summary == "Clone the repository: failed with exit status 128")
    }

    @Test func stopsBeforeTheScriptSaySo() {
        let dirty = presentation(.failed(.check, .uncommittedChanges(count: 3)))
        #expect(dirty.tone == .warning)
        #expect(dirty.title == "~/dotfiles has uncommitted changes")
        #expect(dirty.message.hasPrefix("Nexus stopped before running install.sh. 3 files have changes"))
        #expect(dirty.summary == "Check the folder: stopped")
        #expect(dirty.action == .showFolder)

        let mismatch = presentation(.failed(.check, .remoteMismatch(actual: "git@github.com:someone/dotfiles.git")))
        #expect(mismatch.message.contains("Its origin is git@github.com:someone/dotfiles.git, not the URL in Settings."))
        #expect(mismatch.action == .openSettings)

        let diverged = presentation(.failed(.sync, .diverged(ahead: 1, behind: 2)))
        #expect(diverged.message.contains("1 commit not on the remote, and the remote has 2 commits not here"))
    }
}
