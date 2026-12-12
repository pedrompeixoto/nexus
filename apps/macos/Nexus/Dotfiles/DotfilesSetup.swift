import Darwin
import Foundation
import Synchronization

nonisolated enum DotfilesStep: String, CaseIterable, Codable, Sendable {
    case check, sync, script
}

nonisolated enum DotfilesSyncMode: String, Codable, Sendable {
    case clone, pull
}

nonisolated enum DotfilesFailure: Equatable, Codable, Sendable {
    case notARepository
    case insideAnotherRepository(topLevel: String)
    case noOrigin
    case remoteMismatch(actual: String)
    case uncommittedChanges(count: Int)
    case cloneFailed(exitCode: Int32)
    case fetchFailed(exitCode: Int32)
    case noUpstream
    case diverged(ahead: Int, behind: Int)
    case pullFailed(exitCode: Int32)
    case scriptMissing
    case scriptFailed(exitCode: Int32)
    case commandFailed(exitCode: Int32)
    case couldNotStart(String)

    var exitCode: Int32? {
        switch self {
        case let .cloneFailed(code), let .fetchFailed(code), let .pullFailed(code),
             let .scriptFailed(code), let .commandFailed(code):
            code
        default:
            nil
        }
    }
}

nonisolated enum DotfilesOutcome: Equatable, Codable, Sendable {
    case succeeded
    case failed(DotfilesStep, DotfilesFailure)
}

nonisolated enum DotfilesEvent: Equatable, Sendable {
    case stepStarted(DotfilesStep)
    case syncMode(DotfilesSyncMode)
    case command(String)
    case output(Data)
}

nonisolated enum DotfilesItem: Equatable, Sendable {
    case missing, file, emptyFolder, folder
}

nonisolated protocol DotfilesFileSystem: Sendable {
    func item(at url: URL) -> DotfilesItem
}

nonisolated struct LocalFileSystem: DotfilesFileSystem {
    func item(at url: URL) -> DotfilesItem {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .missing }
        guard isDirectory.boolValue else { return .file }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return contents.isEmpty ? .emptyFolder : .folder
    }
}

/// Every command runs through the login shell, so `PATH`, Homebrew's Git and
/// SSH agent settings match the user's terminal.
nonisolated struct DotfilesSetup: Sendable {
    /// Printed before each command, so the login shell's own startup output
    /// stays out of the log and out of the output Nexus reads.
    static let outputMarker = "__nexus_command_output__"

    var runner: any StreamingProcessRunning = SystemProcessRunner()
    var fileSystem: any DotfilesFileSystem = LocalFileSystem()
    var environment: [String: String] = ProcessInfo.processInfo.environment
    var accountShell: String? = DotfilesSetup.accountShell()

    var shell: String {
        for candidate in [environment["SHELL"], accountShell] {
            if let candidate, candidate.hasPrefix("/") { return candidate }
        }
        return "/bin/zsh"
    }

    var commandEnvironment: [String: String] {
        environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }
    }

    @concurrent
    func run(_ config: DotfilesConfig, report: @escaping @Sendable (DotfilesEvent) -> Void) async throws -> DotfilesOutcome {
        let session = Session(setup: self, config: config, report: report)
        return try await session.run()
    }

    static func accountShell() -> String? {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return nil }
        return String(cString: shell)
    }
}

nonisolated enum ShellQuoting {
    private static let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@+=:,./-")

    /// Single quotes, with `'\''` for a quote inside, mean the same in zsh,
    /// bash, sh and fish.
    static func quote(_ argument: String) -> String {
        if !argument.isEmpty, argument.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func join(_ arguments: [String]) -> String {
        arguments.map(quote).joined(separator: " ")
    }
}

private nonisolated struct CommandResult {
    var exitCode: Int32
    var output: String

    var lastLine: String {
        output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
    }
}

private nonisolated struct Session {
    let setup: DotfilesSetup
    let config: DotfilesConfig
    let report: @Sendable (DotfilesEvent) -> Void

    func run() async throws -> DotfilesOutcome {
        report(.stepStarted(.check))
        let mode: DotfilesSyncMode
        switch setup.fileSystem.item(at: config.folder) {
        case .missing, .emptyFolder:
            mode = .clone
        case .file:
            return .failed(.check, .notARepository)
        case .folder:
            if let failure = try await checkRepository() { return .failed(.check, failure) }
            mode = .pull
        }

        report(.syncMode(mode))
        report(.stepStarted(.sync))
        let syncFailure = switch mode {
        case .clone: try await clone()
        case .pull: try await pull()
        }
        if let syncFailure { return .failed(.sync, syncFailure) }

        report(.stepStarted(.script))
        let script = config.folder.appendingPathComponent(config.setupScript)
        guard setup.fileSystem.item(at: script) == .file else { return .failed(.script, .scriptMissing) }
        do {
            let status = try await run(["exec", setup.shell, "./" + config.setupScript], in: config.folder, exec: true)
            return status == 0 ? .succeeded : .failed(.script, .scriptFailed(exitCode: status))
        } catch let error as LaunchError {
            return .failed(.script, .couldNotStart(error.message))
        }
    }

    private func checkRepository() async throws -> DotfilesFailure? {
        do {
            let topLevel = try await capture(["git", "rev-parse", "--show-toplevel"])
            switch topLevel.exitCode {
            case 0: break
            // Git exits with 128 for "not a git repository".
            case 128: return .notARepository
            default: return .commandFailed(exitCode: topLevel.exitCode)
            }
            let found = URL(fileURLWithPath: topLevel.lastLine).resolvingSymlinksInPath().path
            guard found == config.folder.resolvingSymlinksInPath().path else {
                return .insideAnotherRepository(topLevel: DotfilesValidation.abbreviate(found, home: config.home))
            }

            let remote = try await capture(["git", "remote", "get-url", "origin"])
            switch remote.exitCode {
            case 0: break
            // `git remote get-url` exits with 2 when there's no such remote.
            case 2: return .noOrigin
            default: return .commandFailed(exitCode: remote.exitCode)
            }
            guard GitRemote.matches(remote.lastLine, config.repositoryURL) else {
                return .remoteMismatch(actual: remote.lastLine)
            }

            let status = try await capture(["git", "status", "--porcelain"])
            guard status.exitCode == 0 else { return .commandFailed(exitCode: status.exitCode) }
            let changes = status.output.split(whereSeparator: \.isNewline).count
            return changes > 0 ? .uncommittedChanges(count: changes) : nil
        } catch let error as LaunchError {
            return .couldNotStart(error.message)
        }
    }

    private func clone() async throws -> DotfilesFailure? {
        do {
            let status = try await run(["git", "clone", "--", config.repositoryURL, config.folder.path], in: config.home)
            return status == 0 ? nil : .cloneFailed(exitCode: status)
        } catch let error as LaunchError {
            return .couldNotStart(error.message)
        }
    }

    /// Merging the fetched upstream is `git pull --ff-only` without a second
    /// fetch, which the divergence check needs first.
    private func pull() async throws -> DotfilesFailure? {
        do {
            let fetch = try await run(["git", "fetch"], in: config.folder)
            guard fetch == 0 else { return .fetchFailed(exitCode: fetch) }

            let counts = try await capture(["git", "rev-list", "--left-right", "--count", "HEAD...@{upstream}"])
            switch counts.exitCode {
            case 0: break
            // No upstream, or a detached HEAD.
            case 128: return .noUpstream
            default: return .commandFailed(exitCode: counts.exitCode)
            }
            let numbers = counts.lastLine.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            guard numbers.count == 2 else { return .commandFailed(exitCode: counts.exitCode) }
            if numbers[0] > 0, numbers[1] > 0 { return .diverged(ahead: numbers[0], behind: numbers[1]) }

            let merge = try await run(["git", "merge", "--ff-only", "@{upstream}"], in: config.folder)
            return merge == 0 ? nil : .pullFailed(exitCode: merge)
        } catch let error as LaunchError {
            return .couldNotStart(error.message)
        }
    }

    private func capture(_ arguments: [String]) async throws -> CommandResult {
        let collected = Collected()
        let status = try await run(arguments, in: config.folder, collect: collected)
        return CommandResult(exitCode: status, output: String(decoding: collected.data, as: UTF8.self))
    }

    private func run(_ arguments: [String], in folder: URL, exec: Bool = false, collect: Collected? = nil) async throws -> Int32 {
        let shown = exec ? Array(arguments.dropFirst()) : arguments
        report(.command(shown.map { DotfilesValidation.abbreviate(ShellQuoting.quote($0), home: config.home) }.joined(separator: " ")))
        let filter = MarkerFilter(marker: DotfilesSetup.outputMarker)
        let report = report
        let command = "echo \(DotfilesSetup.outputMarker); " + ShellQuoting.join(arguments)
        let status: Int32
        do {
            status = try await setup.runner.stream(
                URL(fileURLWithPath: setup.shell),
                arguments: ["-l", "-c", command],
                environment: setup.commandEnvironment,
                currentDirectory: folder
            ) { chunk in
                let data = filter.feed(chunk)
                guard !data.isEmpty else { return }
                collect?.append(data)
                report(.output(data))
            }
        } catch {
            if isCancellation(error) || Task.isCancelled { throw CancellationError() }
            throw LaunchError(message: "\(setup.shell): \(error.localizedDescription)")
        }
        let rest = filter.finish()
        if !rest.isEmpty {
            collect?.append(rest)
            report(.output(rest))
        }
        return status
    }
}

private nonisolated struct LaunchError: Error {
    let message: String
}

private nonisolated final class Collected: Sendable {
    private let buffer = Mutex(Data())
    var data: Data { buffer.withLock { $0 } }
    func append(_ data: Data) { buffer.withLock { $0.append(data) } }
}

/// If the marker never comes, the shell failed before the command, so
/// `finish()` returns what it held back for the log.
nonisolated final class MarkerFilter: Sendable {
    private struct State {
        var pending = Data()
        var passing = false
    }

    private let marker: Data
    private let state = Mutex(State())

    init(marker: String) {
        self.marker = Data((marker + "\n").utf8)
    }

    func feed(_ chunk: Data) -> Data {
        state.withLock { state in
            if state.passing { return chunk }
            state.pending.append(chunk)
            guard let range = state.pending.firstRange(of: marker) else { return Data() }
            state.passing = true
            let rest = Data(state.pending[range.upperBound...])
            state.pending = Data()
            return rest
        }
    }

    func finish() -> Data {
        state.withLock { state in
            defer { state.pending = Data() }
            return state.passing ? Data() : state.pending
        }
    }
}
