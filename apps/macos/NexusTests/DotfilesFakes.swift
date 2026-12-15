import Foundation
import Synchronization
@testable import Nexus

final class FakeShell: StreamingProcessRunning {
    struct Reply {
        var exitCode: Int32 = 0
        var output = ""
    }

    struct Call: Equatable {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
        let currentDirectory: URL

        /// The command after the output marker, as the login shell gets it.
        var command: String {
            let full = arguments.last ?? ""
            let prefix = "echo \(DotfilesSetup.outputMarker); "
            return full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : full
        }
    }

    static let profileNoise = "Agent pid 4242\n"

    private let replies: [String: Reply]
    private let launchError: (any Error)?
    private let calls = Mutex<[Call]>([])

    /// `replies` maps a command, as `Call.command` shows it, to its reply.
    /// Commands without one succeed with no output.
    init(_ replies: [String: Reply] = [:], launchError: (any Error)? = nil) {
        self.replies = replies
        self.launchError = launchError
    }

    var recordedCalls: [Call] { calls.withLock { $0 } }
    var commands: [String] { recordedCalls.map(\.command) }

    func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        output: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32 {
        let call = Call(executable: executable, arguments: arguments, environment: environment, currentDirectory: currentDirectory)
        calls.withLock { $0.append(call) }
        if let launchError { throw launchError }
        let reply = replies[call.command] ?? Reply()
        // Like a real login shell: startup output first, then the marker,
        // split mid-line to exercise the filter.
        let text = Self.profileNoise + DotfilesSetup.outputMarker + "\n" + reply.output
        let bytes = Data(text.utf8)
        let middle = Self.profileNoise.utf8.count + 5
        output(bytes.prefix(middle))
        output(bytes.dropFirst(middle))
        return reply.exitCode
    }
}

final class FakeFileSystem: DotfilesFileSystem {
    private let items: [String: DotfilesItem]

    init(_ items: [String: DotfilesItem]) {
        self.items = items
    }

    func item(at url: URL) -> DotfilesItem {
        items[url.path] ?? .missing
    }
}

/// Holds every command until `release()`, to look at the model mid-run.
final class GatedShell: StreamingProcessRunning {
    private let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
    private let released = Mutex(false)
    private let count = Mutex(0)

    var callCount: Int { count.withLock { $0 } }

    func release() {
        released.withLock { $0 = true }
        gate.withLock { $0?.resume(); $0 = nil }
    }

    func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        output: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32 {
        count.withLock { $0 += 1 }
        output(Data("\(DotfilesSetup.outputMarker)\nworking\n".utf8))
        if !released.withLock({ $0 }) {
            await withCheckedContinuation { continuation in
                let alreadyReleased = released.withLock { $0 }
                if alreadyReleased {
                    continuation.resume()
                } else {
                    gate.withLock { $0 = continuation }
                }
            }
        }
        return 0
    }
}

enum DotfilesFixture {
    static let home = URL(fileURLWithPath: "/Users/test")
    static let folder = URL(fileURLWithPath: "/Users/test/dotfiles")
    static let url = "git@github.com:you/dotfiles.git"

    static let config = DotfilesConfig(repositoryURL: url, folder: folder, setupScript: "install.sh", home: home)

    static let scriptPresent: [String: DotfilesItem] = ["/Users/test/dotfiles/install.sh": .file]
    static let repoPresent: [String: DotfilesItem] = ["/Users/test/dotfiles": .folder, "/Users/test/dotfiles/install.sh": .file]

    static let cleanRepo: [String: FakeShell.Reply] = [
        "git rev-parse --show-toplevel": .init(output: "/Users/test/dotfiles\n"),
        "git remote get-url origin": .init(output: url + "\n"),
        "git rev-list --left-right --count 'HEAD...@{upstream}'": .init(output: "0\t2\n"),
    ]

    static func setup(_ shell: FakeShell, files: [String: DotfilesItem], environment: [String: String] = ["SHELL": "/bin/zsh"]) -> DotfilesSetup {
        DotfilesSetup(runner: shell, fileSystem: FakeFileSystem(files), environment: environment, accountShell: nil)
    }

    static func replies(_ overrides: [String: FakeShell.Reply]) -> [String: FakeShell.Reply] {
        cleanRepo.merging(overrides) { $1 }
    }
}

final class EventRecorder: Sendable {
    private let events = Mutex<[DotfilesEvent]>([])

    var all: [DotfilesEvent] { events.withLock { $0 } }

    var output: String {
        all.reduce(into: "") { text, event in
            if case let .output(data) = event { text += String(decoding: data, as: UTF8.self) }
        }
    }

    var commands: [String] {
        all.compactMap { if case let .command(command) = $0 { command } else { nil } }
    }

    var steps: [DotfilesStep] {
        all.compactMap { if case let .stepStarted(step) = $0 { step } else { nil } }
    }

    func record(_ event: DotfilesEvent) {
        events.withLock { $0.append(event) }
    }
}
