import Foundation

/// The `claude` command lines for a review.
///
/// The review is an ordinary Claude Code session in a terminal, with the
/// user's own settings, hooks, MCP servers and permission mode. So it's on the
/// Agents screen like any other, and it asks the user what their settings say
/// to ask. The worktree holds the pull request's files, and Claude Code also
/// reads the settings in there once the user trusts the repo.
nonisolated struct ReviewCommand: Equatable, Sendable {
    static let defaultSkill = "code-review"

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
        Review only: unless the user asks for it in this session, don't push, comment, approve, request changes or edit files, \
        on GitHub or here. End with your findings. Nexus, the app that started you, drafts a reply for each, which the user posts.
        """
    }

    /// Starts the review.
    var reviewArguments: [String] {
        ["--session-id", sessionID, "--name", name] + sessionArguments + ["--", prompt]
    }

    /// Opens the session again, and goes on with the review if it wasn't done.
    func resumeArguments(isDone: Bool) -> [String] {
        ["--resume", sessionID] + sessionArguments + (isDone ? [] : ["--", "This session was closed before the review was done. Go on with it."])
    }

    private var sessionArguments: [String] {
        ["--settings", settingsFile.path, "--append-system-prompt", context] + (plugin.map { ["--plugin-dir", $0.path] } ?? [])
    }

    /// Writes a reply for each finding, once the review is done. It works in the
    /// background on a copy of the session that isn't saved, so the session in
    /// the terminal ends with the review. Without hooks, so the copy isn't
    /// another agent on the Agents screen.
    var draftArguments: [String] {
        [
            "-p",
            "--resume", sessionID, "--fork-session", "--no-session-persistence",
            "--output-format", "json",
            "--json-schema", Self.draftSchema,
            "--permission-prompts", "none",
            "--tools", "Read,Grep,Glob",
            "--strict-mcp-config",
            "--settings", #"{"disableAllHooks": true}"#,
        ]
    }

    static let draftPrompt = """
        Turn the findings of your review into comments for the pull request, one per finding and in the same order. \
        For each one give: file (relative to the repository) and line, as in the finding, if it's about one; \
        severity; problem: what's wrong and what happens because of it, in a sentence or two; and reply: the comment to post \
        on that line, written to the author by the person who reviews. Keep a reply short and plain. Say what goes wrong, \
        suggest a fix, and don't repeat the file and line. Only include what your review reported. \
        If it reported nothing, return an empty list. Set complete to false if the review itself isn't done, such as when \
        it was interrupted, or when you ended with a question or with an answer to something else.
        """

    static let draftSchema = #"""
        {"type":"object","additionalProperties":false,"required":["complete","findings"],"properties":{"complete":{"type":"boolean"},"findings":{"type":"array","items":\#
        {"type":"object","additionalProperties":false,"required":["severity","problem","reply"],"properties":{\#
        "file":{"type":"string"},"line":{"type":"integer"},"severity":{"type":"string","enum":["important","minor"]},\#
        "problem":{"type":"string"},"reply":{"type":"string"}}}}}}
        """#

    /// Passed with `--settings`, which adds to the user's own. The hooks tell
    /// Nexus when the session started and when it ended a turn.
    static func settings(directory: ReviewDirectory) -> Data {
        func hook(_ command: String) -> [[String: Any]] {
            [["hooks": [["type": "command", "command": command, "timeout": 5]]]]
        }
        // Moved into place, so Nexus never reads half of it.
        func save(to file: URL) -> String {
            let new = shellQuoted(file.path + ".new")
            return "cat > \(new) && mv \(new) \(shellQuoted(file.path))"
        }
        let goesOn = "rm -f \(shellQuoted(directory.stopped.path))"
        let settings: [String: Any] = [
            "hooks": [
                "UserPromptSubmit": hook("touch \(shellQuoted(directory.started.path)); \(goesOn)"),
                "Stop": hook("\(goesOn); \(save(to: directory.lastTurn))"),
                // Instead of Stop, when the API failed.
                "StopFailure": hook(save(to: directory.stopped)),
            ],
        ]
        // Only strings and numbers, so this can't fail.
        return (try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// The user's environment, without the markers of a Claude Code session
    /// Nexus itself may run in.
    static func environment(_ base: [String: String]) -> [String: String] {
        var environment = base
        environment["CLAUDECODE"] = nil
        environment["CLAUDE_CODE_ENTRYPOINT"] = nil
        return environment
    }
}

/// The files of one review.
nonisolated struct ReviewDirectory: Equatable, Sendable {
    let url: URL

    var worktree: URL { url.appendingPathComponent("worktree", isDirectory: true) }
    var settings: URL { url.appendingPathComponent("settings.json") }
    var plugin: URL { url.appendingPathComponent("plugin", isDirectory: true) }
    var script: URL { url.appendingPathComponent("review.command") }
    /// The process ID of `claude`.
    var pid: URL { url.appendingPathComponent("pid") }
    /// There once the session got its prompt, so there's one to open again.
    var started: URL { url.appendingPathComponent("started") }
    /// What Claude Code told the `Stop` hook about the last turn that ended.
    var lastTurn: URL { url.appendingPathComponent("last-turn.json") }
    /// The turn whose replies are drafted, since the session may go on meanwhile.
    var draftedTurn: URL { url.appendingPathComponent("drafted-turn.json") }
    /// The turn that stopped before the review was done. Gone once the session goes on.
    var stopped: URL { url.appendingPathComponent("stopped.json") }
    var drafts: URL { url.appendingPathComponent("drafts.json") }
    var draftsLog: URL { url.appendingPathComponent("drafts.log") }
    /// The text of a review from before they ran in a terminal.
    var oldReview: URL { url.appendingPathComponent("review.md") }

    func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

/// A turn of the review's session that ended.
nonisolated struct ReviewTurn: Decodable, Sendable {
    /// These can run for as long as the session does, such as a dev server.
    private static let lastingTasks: Set = ["shell", "monitor"]

    /// What Claude said last, or why the API failed.
    let message: String
    /// Whether it waits for work in the background, such as a subagent, and then goes on.
    let isWaiting: Bool

    enum CodingKeys: String, CodingKey {
        case message = "last_assistant_message", backgroundTasks = "background_tasks"
    }

    init(from decoder: any Decoder) throws {
        struct Task: Decodable { let type: String? }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        message = (try? values.decodeIfPresent(String.self, forKey: .message)) ?? ""
        let tasks = (try? values.decodeIfPresent([Task].self, forKey: .backgroundTasks)) ?? []
        isWaiting = tasks.contains { !Self.lastingTasks.contains($0.type ?? "") }
    }

    /// Nil if there's none.
    static func read(_ file: URL) -> ReviewTurn? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ReviewTurn.self, from: $0) }
    }
}

/// The repository's own review skill or command. It comes from the user's
/// clone, not the pull request, which could change what its review does. So the
/// agent gets it as a plugin for the session.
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
