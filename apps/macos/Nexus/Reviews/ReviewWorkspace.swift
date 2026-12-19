import Foundation
import Synchronization

/// The Git side of a review: checks the user's clone, and makes and removes
/// the worktree the agent works in. Only reads the user's branch, index and
/// working tree; the pull request's head is fetched into a ref of Nexus's own,
/// which is deleted again once the worktree has it.
nonisolated struct ReviewWorkspace: Sendable {
    /// A relative `core.hooksPath`, such as `.githooks`, is a folder of the new
    /// worktree, so `git worktree add` would run the pull request's own
    /// `post-checkout` hook.
    static let noHooks = ("core.hooksPath", "/dev/null")

    var git = URL(fileURLWithPath: "/usr/bin/git")
    var runner: any StreamingProcessRunning = SystemProcessRunner()
    var environment: [String: String]
    var fetchTimeout: Duration = .seconds(180)

    struct Failure: Error, Equatable {
        enum Step: Equatable { case fetch, worktree }
        let step: Step
        let detail: String
    }

    /// The top folder of the clone that holds `folder`, or nil if it isn't in one.
    func repositoryRoot(of folder: URL) async -> URL? {
        guard let result = try? await run(["-C", folder.path, "rev-parse", "--show-toplevel"]), result.status == 0 else {
            return nil
        }
        let path = result.lastLine
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The clone's remote for `repository`, such as `owner/repo`: origin if it
    /// is one, else the first.
    func remote(for repository: String, in root: URL) async -> String? {
        guard let result = try? await run(["-C", root.path, "remote", "-v"]), result.status == 0 else { return nil }
        let matches = result.output.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard parts.count >= 2, Self.url(String(parts[1]), isRepository: repository) else { return nil }
            return String(parts[0])
        }
        return matches.contains("origin") ? "origin" : matches.first
    }

    static func url(_ url: String, isRepository repository: String) -> Bool {
        var text = url.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix(".git") { text.removeLast(4) }
        let name = repository.lowercased()
        return ["github.com/\(name)", "github.com:\(name)"].contains { suffix in
            guard text.hasSuffix(suffix) else { return false }
            // Not another host that ends the same, such as notgithub.com.
            return text.dropLast(suffix.count).last.map { "/@.".contains($0) } ?? true
        }
    }

    /// Fetches the pull request's latest head and adds a detached worktree at
    /// `worktree` from it. Returns the head's commit.
    func checkOut(pullRequest number: Int, remote: String, in root: URL, to worktree: URL, ref: String) async throws -> String {
        // Also when the review is stopped meanwhile, so not in this task.
        let deleteRef = { [self] in await Task { _ = try? await run(["-C", root.path, "update-ref", "-d", ref]) }.value }
        do {
            let sha = try await fetch(pullRequest: number, remote: remote, in: root, to: worktree, ref: ref)
            await deleteRef()
            return sha
        } catch {
            await deleteRef()
            throw error
        }
    }

    private func fetch(pullRequest number: Int, remote: String, in root: URL, to worktree: URL, ref: String) async throws -> String {
        let fetch = try await withTimeout(fetchTimeout) { [self] in
            try await run([
                "-C", root.path, "fetch", "--quiet", "--no-tags", "--no-write-fetch-head",
                remote, "+refs/pull/\(number)/head:\(ref)",
            ])
        }
        guard fetch.status == 0 else { throw Failure(step: .fetch, detail: Self.detail(fetch, or: "git fetch exited with \(fetch.status).")) }
        let parse = try await run(["-C", root.path, "rev-parse", "--verify", "\(ref)^{commit}"])
        let sha = parse.lastLine
        guard parse.status == 0, !sha.isEmpty else { throw Failure(step: .fetch, detail: Self.detail(parse, or: "Can't read the fetched commit.")) }
        let add = try await run(["-C", root.path, "worktree", "add", "--quiet", "--detach", worktree.path, sha])
        guard add.status == 0 else { throw Failure(step: .worktree, detail: Self.detail(add, or: "git worktree add exited with \(add.status).")) }
        return sha
    }

    /// Removes the worktree, even if it has changes, and forgets it.
    func remove(worktree: URL, from root: URL?) async {
        if let root {
            _ = try? await run(["-C", root.path, "worktree", "remove", "--force", worktree.path])
        }
        try? FileManager.default.removeItem(at: worktree)
        if let root {
            _ = try? await run(["-C", root.path, "worktree", "prune"])
        }
    }

    private static func detail(_ result: GitResult, or fallback: String) -> String {
        result.lastLine.isEmpty ? fallback : result.lastLine
    }

    private func run(_ arguments: [String]) async throws -> GitResult {
        let (key, value) = Self.noHooks
        let output = OutputBuffer()
        let status = try await runner.stream(
            git, arguments: ["-c", "\(key)=\(value)"] + arguments, environment: environment,
            currentDirectory: URL(fileURLWithPath: "/")
        ) { output.append($0) }
        return GitResult(status: status, output: output.text)
    }
}

nonisolated private struct GitResult: Sendable {
    var status: Int32
    /// Standard output and error, so Git's answer is its last line.
    var output: String

    var lastLine: String {
        output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? ""
    }
}

nonisolated private final class OutputBuffer: Sendable {
    private let data = Mutex(Data())
    var text: String { data.withLock { String(decoding: $0, as: UTF8.self) } }
    func append(_ chunk: Data) { data.withLock { $0.append(chunk) } }
}

/// `@unchecked Sendable`: `Process.terminate()` and `processIdentifier` are
/// safe to use from any thread.
nonisolated final class ProcessHandle: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    func kill() {
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }
}
