import Foundation
import Testing
@testable import Nexus

struct DotfilesSetupTests {
    private typealias F = DotfilesFixture

    private func run(_ shell: FakeShell, files: [String: DotfilesItem]) async throws -> (DotfilesOutcome, EventRecorder) {
        let recorder = EventRecorder()
        let outcome = try await F.setup(shell, files: files).run(F.config) { recorder.record($0) }
        return (outcome, recorder)
    }

    @Test func missingFolderClonesThenRunsTheScript() async throws {
        let shell = FakeShell()
        let (outcome, events) = try await run(shell, files: F.scriptPresent)
        #expect(outcome == .succeeded)
        #expect(shell.commands == [
            "git clone -- git@github.com:you/dotfiles.git /Users/test/dotfiles",
            "exec /bin/zsh ./install.sh",
        ])
        #expect(events.steps == [.check, .sync, .script])
        #expect(events.all.contains(.syncMode(.clone)))
        #expect(events.commands == ["git clone -- git@github.com:you/dotfiles.git ~/dotfiles", "/bin/zsh ./install.sh"])
    }

    @Test func emptyFolderClonesIntoIt() async throws {
        let shell = FakeShell()
        let (outcome, _) = try await run(shell, files: F.scriptPresent.merging(["/Users/test/dotfiles": .emptyFolder]) { $1 })
        #expect(outcome == .succeeded)
        #expect(shell.commands.first?.hasPrefix("git clone") == true)
    }

    @Test func fileInPlaceOfTheFolderStops() async throws {
        let shell = FakeShell()
        let (outcome, _) = try await run(shell, files: ["/Users/test/dotfiles": .file])
        #expect(outcome == .failed(.check, .notARepository))
        #expect(shell.commands.isEmpty)
    }

    @Test func existingRepoFastForwardsThenRunsTheScript() async throws {
        let shell = FakeShell(F.cleanRepo)
        let (outcome, events) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .succeeded)
        #expect(shell.commands == [
            "git rev-parse --show-toplevel",
            "git remote get-url origin",
            "git status --porcelain",
            "git fetch",
            "git rev-list --left-right --count 'HEAD...@{upstream}'",
            "git merge --ff-only '@{upstream}'",
            "exec /bin/zsh ./install.sh",
        ])
        #expect(events.all.contains(.syncMode(.pull)))
        #expect(shell.recordedCalls.allSatisfy { $0.currentDirectory == F.folder })
    }

    @Test func localCommitsAheadOfTheRemoteStillRunTheScript() async throws {
        let shell = FakeShell(F.replies(["git rev-list --left-right --count 'HEAD...@{upstream}'": .init(output: "2\t0\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .succeeded)
    }

    @Test func folderThatIsNotARepoStops() async throws {
        let shell = FakeShell(F.replies(["git rev-parse --show-toplevel": .init(exitCode: 128, output: "fatal: not a git repository\n")]))
        let (outcome, events) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.check, .notARepository))
        #expect(shell.commands == ["git rev-parse --show-toplevel"])
        #expect(events.output == "fatal: not a git repository\n")
    }

    @Test func folderInsideAnotherRepoStops() async throws {
        let shell = FakeShell(F.replies(["git rev-parse --show-toplevel": .init(output: "/Users/test\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.check, .insideAnotherRepository(topLevel: "~")))
        #expect(!shell.commands.contains { $0.contains("install.sh") })
    }

    @Test func mismatchedRemoteStops() async throws {
        let shell = FakeShell(F.replies(["git remote get-url origin": .init(output: "git@github.com:someone-else/dotfiles.git\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.check, .remoteMismatch(actual: "git@github.com:someone-else/dotfiles.git")))
        #expect(shell.commands.count == 2)
    }

    @Test func missingOriginStops() async throws {
        let shell = FakeShell(F.replies(["git remote get-url origin": .init(exitCode: 2, output: "error: No such remote 'origin'\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.check, .noOrigin))
    }

    @Test func remoteInAnotherSpellingOfTheSameRepoMatches() async throws {
        let shell = FakeShell(F.replies(["git remote get-url origin": .init(output: "https://github.com/you/dotfiles\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .succeeded)
    }

    @Test func dirtyRepoStops() async throws {
        let shell = FakeShell(F.replies(["git status --porcelain": .init(output: " M zshrc\n?? notes.txt\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.check, .uncommittedChanges(count: 2)))
        #expect(shell.commands.last == "git status --porcelain")
    }

    @Test func divergedRepoStopsBeforeMerging() async throws {
        let shell = FakeShell(F.replies(["git rev-list --left-right --count 'HEAD...@{upstream}'": .init(output: "1\t3\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.sync, .diverged(ahead: 1, behind: 3)))
        #expect(shell.commands.last == "git rev-list --left-right --count 'HEAD...@{upstream}'")
    }

    @Test func branchWithoutUpstreamStops() async throws {
        let shell = FakeShell(F.replies(["git rev-list --left-right --count 'HEAD...@{upstream}'": .init(exitCode: 128)]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.sync, .noUpstream))
    }

    @Test func failedCloneStopsWithItsExitStatusAndOutput() async throws {
        let shell = FakeShell([
            "git clone -- git@github.com:you/dotfiles.git /Users/test/dotfiles": .init(
                exitCode: 128,
                output: "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n"
            ),
        ])
        let (outcome, events) = try await run(shell, files: F.scriptPresent)
        #expect(outcome == .failed(.sync, .cloneFailed(exitCode: 128)))
        #expect(events.output.contains("Permission denied (publickey)"))
        #expect(shell.commands.count == 1)
    }

    @Test func failedFetchStops() async throws {
        let shell = FakeShell(F.replies(["git fetch": .init(exitCode: 128, output: "fatal: unable to access\n")]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.sync, .fetchFailed(exitCode: 128)))
        #expect(shell.commands.last == "git fetch")
    }

    @Test func failedFastForwardStops() async throws {
        let shell = FakeShell(F.replies(["git merge --ff-only '@{upstream}'": .init(exitCode: 1)]))
        let (outcome, _) = try await run(shell, files: F.repoPresent)
        #expect(outcome == .failed(.sync, .pullFailed(exitCode: 1)))
        #expect(!shell.commands.contains { $0.contains("install.sh") })
    }

    @Test func missingScriptStops() async throws {
        let shell = FakeShell()
        let (outcome, _) = try await run(shell, files: [:])
        #expect(outcome == .failed(.script, .scriptMissing))
        #expect(shell.commands.count == 1)
    }

    @Test func failingScriptReportsItsExitStatusAndOutput() async throws {
        let shell = FakeShell(["exec /bin/zsh ./install.sh": .init(exitCode: 3, output: "Linking zshrc\nbrew: command not found\n")])
        let (outcome, events) = try await run(shell, files: F.scriptPresent)
        #expect(outcome == .failed(.script, .scriptFailed(exitCode: 3)))
        #expect(events.output.hasSuffix("Linking zshrc\nbrew: command not found\n"))
    }

    @Test func shellThatCantStartIsReported() async throws {
        let shell = FakeShell(launchError: CocoaError(.fileNoSuchFile))
        let (outcome, _) = try await run(shell, files: F.scriptPresent)
        guard case .failed(.sync, .couldNotStart) = outcome else {
            Issue.record("Expected couldNotStart, got \(outcome)")
            return
        }
    }

    @Test func everyCommandRunsThroughTheLoginShellWithoutPrompts() async throws {
        let shell = FakeShell(F.cleanRepo)
        _ = try await run(shell, files: F.repoPresent)
        for call in shell.recordedCalls {
            #expect(call.executable.path == "/bin/zsh")
            #expect(call.arguments.prefix(2) == ["-l", "-c"])
            #expect(call.arguments.last?.hasPrefix("echo \(DotfilesSetup.outputMarker); ") == true)
            #expect(call.environment["GIT_TERMINAL_PROMPT"] == "0")
            #expect(call.environment["SHELL"] == "/bin/zsh")
        }
    }

    @Test func scriptRunsFromTheRepoFolderWithTheLoginShell() async throws {
        let shell = FakeShell()
        let setup = F.setup(shell, files: ["/Users/test/dotfiles/setup/my install.sh": .file], environment: ["SHELL": "/opt/homebrew/bin/fish"])
        let config = DotfilesConfig(repositoryURL: F.url, folder: F.folder, setupScript: "setup/my install.sh", home: F.home)
        #expect(try await setup.run(config) { _ in } == .succeeded)
        let script = try #require(shell.recordedCalls.last)
        #expect(script.executable.path == "/opt/homebrew/bin/fish")
        #expect(script.command == "exec /opt/homebrew/bin/fish './setup/my install.sh'")
        #expect(script.currentDirectory == F.folder)
    }

    @Test func loginShellStartupOutputIsLeftOut() async throws {
        let shell = FakeShell(F.cleanRepo)
        let (_, events) = try await run(shell, files: F.repoPresent)
        #expect(!events.output.contains("Agent pid"))
        #expect(!events.output.contains(DotfilesSetup.outputMarker))
    }

    @Test func shellComesFromTheEnvironmentThenTheAccount() {
        let shell = FakeShell()
        #expect(DotfilesSetup(runner: shell, environment: ["SHELL": "/bin/bash"], accountShell: "/bin/zsh").shell == "/bin/bash")
        #expect(DotfilesSetup(runner: shell, environment: [:], accountShell: "/usr/local/bin/fish").shell == "/usr/local/bin/fish")
        #expect(DotfilesSetup(runner: shell, environment: ["SHELL": "bash"], accountShell: nil).shell == "/bin/zsh")
    }
}

struct ShellQuotingTests {
    @Test func leavesPlainArgumentsBare() {
        #expect(ShellQuoting.join(["git", "clone", "--", "git@github.com:you/dotfiles.git", "/Users/you/dotfiles"])
            == "git clone -- git@github.com:you/dotfiles.git /Users/you/dotfiles")
    }

    @Test func quotesSpacesBracesAndQuotes() {
        #expect(ShellQuoting.quote("my dotfiles") == "'my dotfiles'")
        #expect(ShellQuoting.quote("@{upstream}") == "'@{upstream}'")
        #expect(ShellQuoting.quote("it's") == "'it'\\''s'")
        #expect(ShellQuoting.quote("") == "''")
        #expect(ShellQuoting.quote("$HOME") == "'$HOME'")
    }
}

struct MarkerFilterTests {
    @Test func dropsEverythingBeforeTheMarkerEvenWhenSplit() {
        let filter = MarkerFilter(marker: "MARK")
        #expect(filter.feed(Data("noise\nMA".utf8)).isEmpty)
        #expect(filter.feed(Data("RK\nhello".utf8)) == Data("hello".utf8))
        #expect(filter.feed(Data(" world\n".utf8)) == Data(" world\n".utf8))
        #expect(filter.finish().isEmpty)
    }

    @Test func keepsTheOutputWhenTheMarkerNeverCame() {
        let filter = MarkerFilter(marker: "MARK")
        #expect(filter.feed(Data("zsh: no such file\n".utf8)).isEmpty)
        #expect(filter.finish() == Data("zsh: no such file\n".utf8))
    }
}
