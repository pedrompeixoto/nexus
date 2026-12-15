import Foundation
import Testing
@testable import Nexus

/// Runs the real login shell and Git against a bare repository in a temp
/// folder. `HOME` points into that folder, so neither the shell nor Git reads
/// the user's own files.
@Suite(.serialized)
struct DotfilesIntegrationTests {
    private let root: URL
    private let bare: URL
    private let folder: URL
    private let environment: [String: String]

    init() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-dotfiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("home"), withIntermediateDirectories: true)
        // The shell's pwd prints the physical path, /private/var/…
        let physical = try #require(realpath(temp.path, nil))
        root = URL(fileURLWithPath: String(cString: physical))
        free(physical)
        bare = root.appendingPathComponent("remote.git")
        folder = root.appendingPathComponent("home/dotfiles")
        environment = [
            "HOME": root.appendingPathComponent("home").path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "SHELL": "/bin/zsh",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test",
            "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test",
            "GIT_COMMITTER_EMAIL": "test@example.com",
        ]
        try git("init", "--bare", "-b", "main", bare.path, in: root)
        let seed = root.appendingPathComponent("seed")
        try git("clone", bare.path, seed.path, in: root)
        try """
            echo "setting up from $(pwd)"
            echo "prompt=$GIT_TERMINAL_PROMPT"
            read answer || echo "no input"
            pwd > "$HOME/ran.txt"
            """.write(to: seed.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
        try git("add", ".", in: seed)
        try git("commit", "-m", "Add install script", in: seed)
        try git("push", "origin", "main", in: seed)
    }

    private var config: DotfilesConfig {
        DotfilesConfig(repositoryURL: bare.path, folder: folder, setupScript: "install.sh", home: root.appendingPathComponent("home"))
    }

    private var ranFile: URL { root.appendingPathComponent("home/ran.txt") }

    private func setUp() async throws -> (DotfilesOutcome, EventRecorder) {
        let recorder = EventRecorder()
        let setup = DotfilesSetup(environment: environment, accountShell: nil)
        let outcome = try await setup.run(config) { recorder.record($0) }
        return (outcome, recorder)
    }

    private func pushChange(_ file: String, contents: String? = nil) throws {
        let other = root.appendingPathComponent("other")
        if !FileManager.default.fileExists(atPath: other.path) {
            try git("clone", bare.path, other.path, in: root)
        }
        try git("pull", "--ff-only", in: other)
        try (contents ?? "\(file)\n").write(to: other.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try git("add", ".", in: other)
        try git("commit", "-m", "Add \(file)", in: other)
        try git("push", "origin", "main", in: other)
    }

    @Test func clonesThenFastForwardsAndRunsTheScriptEachTime() async throws {
        defer { try? FileManager.default.removeItem(at: root) }

        let (cloned, cloneEvents) = try await setUp()
        #expect(cloned == .succeeded)
        #expect(try String(contentsOf: ranFile, encoding: .utf8) == folder.path + "\n")
        #expect(cloneEvents.output.contains("setting up from \(folder.path)"))
        #expect(cloneEvents.output.contains("prompt=0"))
        #expect(cloneEvents.output.contains("no input"))

        try FileManager.default.removeItem(at: ranFile)
        try pushChange("zshrc")
        let (pulled, pullEvents) = try await setUp()
        #expect(pulled == .succeeded)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("zshrc").path))
        #expect(FileManager.default.fileExists(atPath: ranFile.path))
        #expect(pullEvents.all.contains(.syncMode(.pull)))
    }

    @Test func stopsOnUncommittedChangesWithoutRunningTheScript() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await setUp()
        try FileManager.default.removeItem(at: ranFile)
        try "edited\n".write(to: folder.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)

        let (outcome, _) = try await setUp()
        #expect(outcome == .failed(.check, .uncommittedChanges(count: 1)))
        #expect(!FileManager.default.fileExists(atPath: ranFile.path))
    }

    @Test func stopsWhenTheBranchHasDiverged() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await setUp()
        try FileManager.default.removeItem(at: ranFile)
        try "local\n".write(to: folder.appendingPathComponent("local.txt"), atomically: true, encoding: .utf8)
        try git("add", ".", in: folder)
        try git("commit", "-m", "Local change", in: folder)
        try pushChange("remote.txt")

        let (outcome, _) = try await setUp()
        #expect(outcome == .failed(.sync, .diverged(ahead: 1, behind: 1)))
        #expect(!FileManager.default.fileExists(atPath: ranFile.path))
    }

    @Test func stopsOnAFolderThatIsNotARepoOrHasAnotherRemote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "notes\n".write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let (notRepo, _) = try await setUp()
        #expect(notRepo == .failed(.check, .notARepository))

        try FileManager.default.removeItem(at: folder)
        try git("clone", bare.path, folder.path, in: root)
        try git("remote", "set-url", "origin", root.appendingPathComponent("elsewhere.git").path, in: folder)
        let (mismatch, _) = try await setUp()
        #expect(mismatch == .failed(.check, .remoteMismatch(actual: root.appendingPathComponent("elsewhere.git").path)))
    }

    @Test func reportsAFailingCloneAndAFailingScript() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = DotfilesConfig(
            repositoryURL: root.appendingPathComponent("missing.git").path,
            folder: folder,
            setupScript: "install.sh",
            home: config.home
        )
        let recorder = EventRecorder()
        let failedClone = try await DotfilesSetup(environment: environment, accountShell: nil).run(missing) { recorder.record($0) }
        #expect(failedClone == .failed(.sync, .cloneFailed(exitCode: 128)))
        #expect(recorder.output.contains("does not exist"))

        try pushChange("install.sh", contents: "echo \"about to fail\"\nexit 3\n")
        let (failedScript, events) = try await setUp()
        #expect(failedScript == .failed(.script, .scriptFailed(exitCode: 3)))
        #expect(events.output.hasSuffix("about to fail\n"))
    }

    @discardableResult
    private func git(_ arguments: String..., in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw GitFixtureError(message: "git \(arguments.joined(separator: " ")): \(text)")
        }
        return text
    }
}

private struct GitFixtureError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}
