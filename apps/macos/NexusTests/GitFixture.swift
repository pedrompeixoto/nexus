import Foundation
import Testing

/// Real Git repositories in a temp folder: `remote`, and a `clone` of it.
/// Making them takes Git many runs, so a suite makes them once, as a template,
/// and each test gets a copy of its own.
struct GitFixture: Sendable {
    let root: URL

    var remote: URL { root.appendingPathComponent("github.com/acme/app.git") }
    var clone: URL { root.appendingPathComponent("clone") }

    /// `HOME` points into the folder, so Git doesn't read the user's own files.
    var environment: [String: String] {
        [
            "HOME": root.path, "PATH": "\(root.path)/bin:/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
        ]
    }

    private init(name: String) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let physical = try #require(realpath(temp.path, nil))
        root = URL(fileURLWithPath: String(cString: physical))
        free(physical)
    }

    /// `fill` adds what the suite needs. Only the clone's remote may hold the
    /// template's path, because a copy is somewhere else.
    static func template(_ name: String, fill: @escaping @Sendable (GitFixture) throws -> Void) -> Task<GitFixture, any Error> {
        Task.detached {
            try await onOwnThread { try makeTemplate(name, fill: fill) }
        }
    }

    static func copy(of template: Task<GitFixture, any Error>, name: String) async throws -> GitFixture {
        let template = try await template.value
        return try await onOwnThread { try template.copy(name: name) }
    }

    /// Waiting for Git on one of Swift's few shared threads would keep them from
    /// the tests that measure time.
    private static func onOwnThread(_ work: @escaping @Sendable () throws -> GitFixture) async throws -> GitFixture {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread { continuation.resume(with: Result { try work() }) }
        }
    }

    private static func makeTemplate(_ name: String, fill: (GitFixture) throws -> Void) throws -> GitFixture {
        let template = try GitFixture(name: name)
        try FileManager.default.createDirectory(at: template.root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try template.git(["init", "-q", "--bare", "-b", "main", template.remote.path], in: template.root)
        try template.git(["clone", "-q", template.remote.path, template.clone.path], in: template.root)
        try fill(template)
        return template
    }

    private func copy(name: String) throws -> GitFixture {
        let copy = try GitFixture(name: name)
        for item in try FileManager.default.contentsOfDirectory(atPath: root.path) {
            try FileManager.default.copyItem(at: root.appendingPathComponent(item), to: copy.root.appendingPathComponent(item))
        }
        try copy.git(["remote", "set-url", "origin", copy.remote.path], in: copy.clone)
        return copy
    }

    func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    @discardableResult
    func git(_ arguments: [String], in folder: URL) throws -> String {
        try run(URL(fileURLWithPath: "/usr/bin/git"), arguments, in: folder)
    }

    @discardableResult
    func run(_ executable: URL, _ arguments: [String], in folder: URL) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(executable.lastPathComponent) \(arguments.joined(separator: " "))")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
