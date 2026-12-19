import Foundation

/// The `claude` command lines for a review, and what keeps the agent from
/// changing anything on GitHub.
///
/// The pull request's files aren't trusted. Without `--restricted`, `claude -p`
/// runs the hooks in the worktree's `.claude/settings.json`, so a pull request
/// could run anything on this Mac. With it, Claude Code ignores the user's,
/// the project's and the local settings, and their allow rules with them.
///
/// The agent runs in Manual permission mode, which asks before anything that
/// isn't read-only. The review runs with `-p`, where nobody can answer, so
/// `--permission-prompts none` turns every prompt into a denial. On top of
/// that, deny rules block the commands that write to GitHub, since they win
/// over a skill's `allowed-tools` and over a "yes" in a terminal, and Git's push
/// URL is rewritten to one that can't connect. Nothing touches the user's own
/// Claude Code settings.
nonisolated struct ReviewCommand: Equatable, Sendable {
    static let defaultSkill = "code-review"
    static let permissionMode = "manual"
    /// A push goes to this URL scheme instead, and Git has no helper for it.
    static let blockedPushScheme = "nexus-review-push-blocked://"
    /// `--restricted` leaves out Bash unless it's named.
    static let tools = "Bash,Read,Grep,Glob,Skill,Agent,TodoWrite"

    /// Ways to write to GitHub, as deny rules. They match the command as the
    /// agent usually writes it; the push URL and Manual mode cover the others.
    static let deniedTools: [String] = {
        var rules = ["Edit", "Write", "NotebookEdit", "Bash(git push *)", "Bash(git * push *)", "Bash(gh api *)", "Bash(gh auth *)"]
        let prVerbs = ["review", "comment", "merge", "close", "reopen", "edit", "create", "ready", "lock", "unlock", "update-branch"]
        let issueVerbs = ["comment", "close", "reopen", "edit", "create", "delete", "lock", "unlock", "transfer", "pin"]
        rules += prVerbs.map { "Bash(gh pr \($0) *)" }
        rules += issueVerbs.map { "Bash(gh issue \($0) *)" }
        // The same with flags before the verb, such as `gh pr -R owner/repo review`.
        rules += ["review", "comment", "merge"].map { "Bash(gh * \($0) *)" }
        return rules
    }()

    /// Read-only commands a review needs that Manual mode would ask about.
    static let allowedTools = ["Bash(gh pr view *)", "Bash(gh pr diff *)", "Bash(gh pr checks *)"]

    let claude: URL
    let pullRequest: ReviewTarget
    let sessionID: String
    /// The command to run, such as `code-review`.
    let skill: String
    let settingsFile: URL
    /// The plugin with the repository's own review skill, if it has one.
    var plugin: URL?

    var prompt: String { "/\(skill) \(pullRequest.number)" }

    var name: String { "Review \(pullRequest.repository)#\(pullRequest.number)" }

    var context: String {
        """
        You're reviewing pull request #\(pullRequest.number) of \(pullRequest.repository) (\(pullRequest.url.absoluteString)), \
        checked out at commit \(pullRequest.headSHA) in this folder, a separate worktree made for this review. \
        Review only: don't push, comment, approve, request changes or edit files, on GitHub or here. \
        End with your findings. They stay on this Mac.
        """
    }

    /// The review itself, which runs without a terminal. The prompt goes in
    /// on standard input, so no argument can be mistaken for it.
    var reviewArguments: [String] {
        [
            "-p",
            "--session-id", sessionID,
            "--name", name,
            "--output-format", "text",
            "--permission-prompts", "none",
            "--append-system-prompt", context,
        ] + restrictionArguments()
    }

    /// Writes a reply for each finding, once the review is done. It works on a
    /// copy of the session that isn't saved, so the session in a terminal ends
    /// with the review.
    var draftArguments: [String] {
        [
            "-p",
            "--resume", sessionID, "--fork-session", "--no-session-persistence",
            "--output-format", "json",
            "--json-schema", Self.draftSchema,
            "--permission-prompts", "none",
        ] + restrictionArguments(tools: "Read,Grep,Glob")
    }

    static let draftPrompt = """
        Turn the findings of your review into comments for the pull request, one per finding and in the same order. \
        For each one give: file (relative to the repository) and line, as in the finding, if it's about one; \
        severity; problem: what's wrong and what happens because of it, in a sentence or two; and reply: the comment to post \
        on that line, written to the author by the person who reviews. Keep a reply short and plain. Say what goes wrong, \
        suggest a fix, and don't repeat the file and line. Only include what your review reported. \
        If it reported nothing, return an empty list.
        """

    static let draftSchema = #"""
        {"type":"object","additionalProperties":false,"required":["findings"],"properties":{"findings":{"type":"array","items":\#
        {"type":"object","additionalProperties":false,"required":["severity","problem","reply"],"properties":{\#
        "file":{"type":"string"},"line":{"type":"integer"},"severity":{"type":"string","enum":["important","minor"]},\#
        "problem":{"type":"string"},"reply":{"type":"string"}}}}}}
        """#

    /// Opens the finished review in a terminal, with the same restrictions.
    /// There the user answers any prompt themselves.
    var resumeArguments: [String] {
        ["--resume", sessionID] + restrictionArguments()
    }

    /// `--disallowedTools` takes a list, so it goes last.
    private func restrictionArguments(tools: String = tools) -> [String] {
        [
            "--restricted",
            "--tools", tools,
            "--permission-mode", Self.permissionMode,
            "--settings", settingsFile.path,
            "--strict-mcp-config",
        ] + (plugin.map { ["--plugin-dir", $0.path] } ?? []) + ["--disallowedTools"] + Self.deniedTools
    }

    /// Passed with `--settings`, which `--restricted` still reads.
    static var settings: Data {
        let settings: [String: Any] = [
            // A skill's !`command` would run before any permission check.
            "disableSkillShellExecution": true,
            "permissions": [
                "defaultMode": "default",
                "disableBypassPermissionsMode": "disable",
                "deny": deniedTools,
                "allow": allowedTools,
            ],
        ]
        // Only strings and a Bool, so this can't fail.
        return (try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// The agent's environment: the user's, without the markers of a Claude
    /// Code session Nexus itself may run in, and with pushes blocked.
    static func environment(_ base: [String: String], path: String) -> [String: String] {
        var environment = base
        environment["PATH"] = path
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["CLAUDECODE"] = nil
        environment["CLAUDE_CODE_ENTRYPOINT"] = nil
        // Added after any the user set. An empty prefix matches every URL.
        let index = Int(base["GIT_CONFIG_COUNT"] ?? "") ?? 0
        let config = [("url.\(blockedPushScheme).pushInsteadOf", ""), ReviewWorkspace.noHooks]
        environment["GIT_CONFIG_COUNT"] = String(index + config.count)
        for (offset, (key, value)) in config.enumerated() {
            environment["GIT_CONFIG_KEY_\(index + offset)"] = key
            environment["GIT_CONFIG_VALUE_\(index + offset)"] = value
        }
        return environment
    }
}

/// The repository's own review skill or command. It comes from the user's
/// clone, not the pull request, which could change what its review does.
/// `--restricted` doesn't load a project's skills, so the agent gets it as a
/// plugin for the session.
nonisolated struct ReviewSkill: Equatable, Sendable {
    static let pluginName = "repo"

    let name: String
    /// The skill's folder, or the command's file.
    let source: URL

    var isCommand: Bool { source.pathExtension == "md" }
    /// How a prompt calls it from the plugin.
    var command: String { "\(Self.pluginName):\(name)" }

    /// `review` first, then any other with "review" in its name, the shortest first.
    static func find(in clone: URL) -> ReviewSkill? {
        let claude = clone.appendingPathComponent(".claude")
        let manager = FileManager.default
        let skills = claude.appendingPathComponent("skills")
        var found = ((try? manager.contentsOfDirectory(atPath: skills.path)) ?? []).compactMap { name -> ReviewSkill? in
            let folder = skills.appendingPathComponent(name)
            guard manager.fileExists(atPath: folder.appendingPathComponent("SKILL.md").path) else { return nil }
            return ReviewSkill(name: name, source: folder)
        }
        let commands = claude.appendingPathComponent("commands")
        found += ((try? manager.contentsOfDirectory(atPath: commands.path)) ?? [])
            .filter { $0.hasSuffix(".md") }
            .map { ReviewSkill(name: String($0.dropLast(3)), source: commands.appendingPathComponent($0)) }
        return found
            .filter { $0.name.lowercased().contains("review") && isSafeName($0.name) }
            .min { ($0.name.count, $0.name) < ($1.name.count, $1.name) }
    }

    /// Writes a plugin with only this skill to `folder`.
    func writePlugin(to folder: URL) throws {
        let manager = FileManager.default
        let manifest = folder.appendingPathComponent(".claude-plugin")
        let parent = folder.appendingPathComponent(isCommand ? "commands" : "skills")
        for directory in [manifest, parent] { try manager.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data(#"{"name": "\#(Self.pluginName)", "version": "1.0.0", "description": "The repository's review skill"}"#.utf8)
            .write(to: manifest.appendingPathComponent("plugin.json"))
        // It may be a link to another folder of the clone.
        try manager.copyItem(at: source.resolvingSymlinksInPath(), to: parent.appendingPathComponent(source.lastPathComponent))
    }

    private static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_:".contains($0)) }
    }
}

/// What a review looks at.
nonisolated struct ReviewTarget: Equatable, Codable, Sendable {
    let repository: String
    let number: Int
    let url: URL
    var headSHA: String
}

/// Finds `claude`. Apps launched from the Finder get a minimal `PATH`, so this
/// also looks where the installers put it.
nonisolated struct ClaudeLocator: Sendable {
    var environment: [String: String]
    var fallbackDirectories: [String]

    init(environment: [String: String] = ProcessInfo.processInfo.environment, fallbackDirectories: [String]? = nil) {
        self.environment = environment
        let home = environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        self.fallbackDirectories = fallbackDirectories ?? [
            "\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
        ]
    }

    var searchDirectories: [String] {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (path + fallbackDirectories).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Also what the agent gets as its `PATH`, so it finds the same tools.
    var path: String { searchDirectories.joined(separator: ":") }

    func claude() -> URL? {
        searchDirectories
            .map { URL(fileURLWithPath: $0).appendingPathComponent("claude") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
