import Foundation

/// A script that a terminal runs in a new window: one program in one folder,
/// with its own environment.
nonisolated struct TerminalScript: Sendable {
    let arguments: [String]
    let folder: String
    let environment: [String: String]
    /// The environment Nexus has. The terminal's is much the same, so the script
    /// only sets what's different.
    let base: [String: String]
    /// Gets the program's process ID before it starts.
    var pidFile: URL?
    /// Folders to add at the end of the terminal's own `PATH`.
    var extraPath: [String] = []

    var text: String {
        let exports = environment.keys.sorted().filter { environment[$0] != base[$0] }.map { "export \($0)=\(shellQuoted(environment[$0] ?? ""))" }
        let unsets = base.keys.sorted().filter { environment[$0] == nil }.map { "unset \($0)" }
        var lines = ["#!/bin/sh", "cd \(shellQuoted(folder)) || exit 1"]
        lines += exports
        lines += unsets
        if !extraPath.isEmpty { lines.append("export PATH=\"$PATH\":" + shellQuoted(extraPath.joined(separator: ":"))) }
        if let pidFile {
            let new = shellQuoted(pidFile.path + ".new")
            lines.append("echo $$ > \(new) && mv \(new) \(shellQuoted(pidFile.path)) || exit 1")
        }
        lines += ["exec " + arguments.map(shellQuoted).joined(separator: " "), ""]
        return lines.joined(separator: "\n")
    }

    func write(to file: URL) throws {
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }
}

nonisolated func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

nonisolated func shellQuotedIfNeeded(_ text: String) -> String {
    let isPlain = !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "@%+=:,./_-".contains($0)) }
    return isPlain ? text : shellQuoted(text)
}
