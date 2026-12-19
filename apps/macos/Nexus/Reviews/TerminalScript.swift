import AppKit

/// A script that Terminal runs in a new window: one program in one folder,
/// with its own environment.
nonisolated struct TerminalScript: Sendable {
    let arguments: [String]
    let folder: String
    let environment: [String: String]
    /// The environment Nexus has. Terminal's is much the same, so the script
    /// only sets what's different.
    let base: [String: String]
    /// Gets the program's process ID before it starts.
    var pidFile: URL?

    var text: String {
        let exports = environment.keys.sorted().filter { environment[$0] != base[$0] }.map { "export \($0)=\(shellQuoted(environment[$0] ?? ""))" }
        let unsets = base.keys.sorted().filter { environment[$0] == nil }.map { "unset \($0)" }
        var lines = ["#!/bin/sh", "cd \(shellQuoted(folder)) || exit 1"]
        lines += exports
        lines += unsets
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

    private static let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

    @MainActor static func open(_ script: URL) {
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor static func showTerminal() {
        NSWorkspace.shared.openApplication(at: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}

nonisolated func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

nonisolated func shellQuotedIfNeeded(_ text: String) -> String {
    let isPlain = !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "@%+=:,./_-".contains($0)) }
    return isPlain ? text : shellQuoted(text)
}
