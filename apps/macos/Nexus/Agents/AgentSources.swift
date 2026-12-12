import Darwin
import Foundation

nonisolated protocol BranchReading: Sendable {
    func branch(in folder: String) async -> String?
}

nonisolated struct GitBranchReader: BranchReading {
    var runner: any ProcessRunning = SystemProcessRunner()
    var git = URL(fileURLWithPath: "/usr/bin/git")
    var timeout: Duration = .seconds(2)

    func branch(in folder: String) async -> String? {
        var isFolder: ObjCBool = false
        guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            return nil
        }
        let runner = runner
        let git = git
        let environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false),
            "GIT_OPTIONAL_LOCKS": "0",
        ]
        // The folder comes from an agent's event, so don't let its repo's
        // config start an fsmonitor process.
        let arguments = ["-C", folder, "-c", "core.fsmonitor=false", "branch", "--show-current"]
        guard let result = try? await withTimeout(timeout, operation: {
            try await runner.run(git, arguments: arguments, environment: environment)
        }), result.exitCode == 0 else { return nil }
        return AgentMessage.line(String(decoding: result.standardOutput, as: UTF8.self))
    }
}

nonisolated protocol AgentSessionListing: Sendable {
    func entries() -> [ClaudeSessionDirectory.Entry]
    func isRunning(_ pid: Int32) -> Bool
}

/// Claude Code's live list of sessions, one `<pid>.json` per running
/// session. It isn't a documented interface, so Nexus only reads it to fill
/// in names and catch sessions that started before Nexus, and works without
/// it.
nonisolated struct ClaudeSessionDirectory: AgentSessionListing {
    static let maxFiles = 200
    static let maxFileBytes = 64 * 1024

    struct Entry: Decodable, Equatable, Sendable {
        var pid: Int32
        var sessionId: String
        var cwd: String?
        var name: String?
        var status: String?
        var startedAt: Double?
    }

    let folder: URL

    static var `default`: ClaudeSessionDirectory {
        ClaudeSessionDirectory(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions"))
    }

    func entries() -> [Entry] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else {
            return []
        }
        return files.filter { $0.pathExtension == "json" }.prefix(Self.maxFiles).compactMap { file in
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maxFileBytes,
                  let data = try? Data(contentsOf: file),
                  let entry = try? JSONDecoder().decode(Entry.self, from: data),
                  AgentMessage.isValidID(entry.sessionId)
            else { return nil }
            return entry
        }
    }

    func isRunning(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}
