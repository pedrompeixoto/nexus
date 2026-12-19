import Foundation
import Testing
@testable import Nexus

struct ReviewCommandTests {
    private let command = ReviewCommand(
        claude: URL(fileURLWithPath: "/bin/claude"),
        pullRequest: ReviewTarget(repository: "acme/app", number: 7, url: URL(string: "https://github.com/acme/app/pull/7")!, headSHA: "abc"),
        sessionID: "id", skill: ReviewCommand.defaultSkill, settingsFile: Self.directory.settings
    )
    private static let directory = ReviewDirectory(url: URL(fileURLWithPath: "/tmp/it's a review"))

    @Test func withoutASkillOfItsOwnItRunsCodeReview() {
        #expect(command.prompt == "/code-review 7")
        #expect(!command.reviewArguments.contains("--plugin-dir"))
    }

    /// An ordinary session: what it may do is up to the user's own settings.
    @Test func theSessionKeepsTheUsersOwnSettings() throws {
        for arguments in [command.reviewArguments, command.resumeArguments(isDone: true), command.resumeArguments(isDone: false)] {
            #expect(!arguments.contains("-p"))
            for flag in ["--restricted", "--tools", "--permission-mode", "--disallowedTools", "--strict-mcp-config", "--setting-sources"] {
                #expect(!arguments.contains(flag))
            }
        }
        #expect(command.reviewArguments.suffix(2) == ["--", "/code-review 7"])
        #expect(command.resumeArguments(isDone: true).prefix(2) == ["--resume", "id"])
        #expect(!command.resumeArguments(isDone: true).contains("--"))
        #expect(command.resumeArguments(isDone: false).contains("--"))
        let settings = try #require(JSONSerialization.jsonObject(with: ReviewCommand.settings(directory: Self.directory)) as? [String: Any])
        #expect(Array(settings.keys) == ["hooks"])
    }

    @Test(arguments: [
        (#"{"last_assistant_message":"Done","background_tasks":[]}"#, "Done", false), (#"{"last_assistant_message":"Done"}"#, "Done", false),
        (#"{"last_assistant_message":"Waiting","background_tasks":[{"id":"1","type":"subagent"}]}"#, "Waiting", true),
        // A dev server that's left running.
        (#"{"last_assistant_message":"Done","background_tasks":[{"id":"1","type":"shell"}]}"#, "Done", false), ("{}", "", false),
    ])
    func aTurnThatWaitsForSubagentsIsntTheLast(payload: String, message: String, isWaiting: Bool) throws {
        let turn = try JSONDecoder().decode(ReviewTurn.self, from: Data(payload.utf8))
        #expect(turn.message == message)
        #expect(turn.isWaiting == isWaiting)
    }

    @Test func draftsComeFromACopyOfTheSessionThatIsntSaved() throws {
        let arguments = command.draftArguments
        #expect(arguments[try #require(arguments.firstIndex(of: "--resume")) + 1] == "id")
        #expect(arguments.contains("--fork-session"))
        #expect(arguments.contains("--no-session-persistence"))
        #expect(arguments[try #require(arguments.firstIndex(of: "--tools")) + 1] == "Read,Grep,Glob")
        #expect(arguments[try #require(arguments.firstIndex(of: "--permission-prompts")) + 1] == "none")
        #expect(arguments[try #require(arguments.firstIndex(of: "--settings")) + 1].contains("disableAllHooks"))
        let schema = arguments[try #require(arguments.firstIndex(of: "--json-schema")) + 1]
        #expect(try JSONSerialization.jsonObject(with: Data(schema.utf8)) is [String: Any])
    }

    @Test func theSessionIsntPartOfAnotherOne() {
        let environment = ReviewCommand.environment(["GIT_CONFIG_COUNT": "1", "PATH": "/bin", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli"])
        #expect(environment == ["GIT_CONFIG_COUNT": "1", "PATH": "/bin"])
    }

    /// A terminal has the `PATH` of the user's shell, which Nexus doesn't know.
    @Test func theScriptAddsToTheTerminalsPath() {
        let script = TerminalScript(arguments: ["claude"], folder: "/a", environment: ["PATH": "/bin"], base: ["PATH": "/bin"], extraPath: ["/b", "/c d"])
        #expect(script.text.contains(#"export PATH="$PATH":'/b:/c d'"#))
        #expect(script.text.components(separatedBy: "export ").count == 2)
    }

    @Test(arguments: [
        ("https://github.com/acme/app.git", true), ("https://github.com/Acme/App/", true), ("git@github.com:acme/app.git", true),
        ("ssh://git@github.com/acme/app", true), ("https://token@github.com/acme/app", true), ("github.com/acme/app", true),
        ("https://github.com/acme/app2", false), ("https://github.com/other/app", false),
        ("https://notgithub.com/acme/app", false), ("https://gitlab.com/acme/app", false),
    ])
    func matchesTheRepositorysRemotes(url: String, matches: Bool) {
        #expect(ReviewWorkspace.url(url, isRepository: "acme/app") == matches)
    }

    @Test func findsTheRepositorysReviewSkill() throws {
        let clone = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: clone) }
        func add(_ path: String) throws {
            let file = clone.appendingPathComponent(".claude").appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        #expect(ReviewSkill.find(in: clone) == nil)
        try add("skills/deploy/SKILL.md")
        try add("skills/preview review/SKILL.md")
        #expect(ReviewSkill.find(in: clone) == nil)
        try add("commands/pr-review.md")
        let found = try #require(ReviewSkill.find(in: clone))
        #expect(found.command == "repo:pr-review")
        let plugin = clone.appendingPathComponent("plugin")
        try found.writePlugin(to: plugin)
        #expect(try String(contentsOf: plugin.appendingPathComponent("commands/pr-review.md"), encoding: .utf8) == "commands/pr-review.md")
        #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: plugin.appendingPathComponent(".claude-plugin/plugin.json"))) is [String: Any])
        try add("skills/review/SKILL.md")
        #expect(ReviewSkill.find(in: clone)?.command == "repo:review")
    }

    @Test func findsClaudeOutsideTheFindersPath() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let locator = ClaudeLocator(environment: ["PATH": "/usr/bin"], fallbackDirectories: [folder.path])
        #expect(locator.claude() == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder.appendingPathComponent("claude").path, contents: nil, attributes: [.posixPermissions: 0o755])
        #expect(locator.claude()?.path == folder.appendingPathComponent("claude").path)
        #expect(locator.path == "/usr/bin:\(folder.path)")
    }
}
