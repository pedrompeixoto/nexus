import Foundation
import Testing
@testable import Nexus

struct ReviewCommandTests {
    private let command = ReviewCommand(
        claude: URL(fileURLWithPath: "/bin/claude"),
        pullRequest: ReviewTarget(repository: "acme/app", number: 7, url: URL(string: "https://github.com/acme/app/pull/7")!, headSHA: "abc"),
        sessionID: "id", skill: ReviewCommand.defaultSkill, settingsFile: URL(fileURLWithPath: "/tmp/settings.json")
    )

    @Test func withoutASkillOfItsOwnItRunsCodeReview() {
        #expect(command.prompt == "/code-review 7")
        #expect(!command.reviewArguments.contains("--plugin-dir"))
    }

    /// In the review, and in the session opened from it.
    @Test func everyRunIsRestricted() throws {
        for arguments in [command.reviewArguments, command.draftArguments, command.resumeArguments] {
            #expect(arguments.contains("--restricted"))
            #expect(arguments.contains("--strict-mcp-config"))
            #expect(arguments[try #require(arguments.firstIndex(of: "--permission-mode")) + 1] == "manual")
            #expect(!arguments.contains { $0.contains("bypass") || $0.contains("dangerously") })
            let denied = arguments[(try #require(arguments.firstIndex(of: "--disallowedTools")) + 1)...]
            for rule in ["Edit", "Write", "Bash(git push *)", "Bash(gh pr comment *)", "Bash(gh pr review *)", "Bash(gh api *)"] {
                #expect(denied.contains(rule))
            }
        }
        let prompts = try #require(command.reviewArguments.firstIndex(of: "--permission-prompts"))
        #expect(command.reviewArguments[prompts + 1] == "none")
    }

    @Test func draftsComeFromACopyOfTheSessionThatIsntSaved() throws {
        let arguments = command.draftArguments
        #expect(arguments[try #require(arguments.firstIndex(of: "--resume")) + 1] == "id")
        #expect(arguments.contains("--fork-session"))
        #expect(arguments.contains("--no-session-persistence"))
        #expect(arguments[try #require(arguments.firstIndex(of: "--tools")) + 1] == "Read,Grep,Glob")
        #expect(arguments[try #require(arguments.firstIndex(of: "--permission-prompts")) + 1] == "none")
        let schema = arguments[try #require(arguments.firstIndex(of: "--json-schema")) + 1]
        #expect(try JSONSerialization.jsonObject(with: Data(schema.utf8)) is [String: Any])
    }

    @Test func settingsTurnOffBypassAndSkillCommands() throws {
        let settings = try #require(JSONSerialization.jsonObject(with: ReviewCommand.settings) as? [String: Any])
        let permissions = try #require(settings["permissions"] as? [String: Any])
        #expect(settings["disableSkillShellExecution"] as? Bool == true)
        #expect(permissions["disableBypassPermissionsMode"] as? String == "disable")
        #expect(permissions["deny"] as? [String] == ReviewCommand.deniedTools)
    }

    @Test func gitConfigIsAddedAfterTheUsersOwn() {
        let environment = ReviewCommand.environment(
            ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "user.name", "GIT_CONFIG_VALUE_0": "Me", "CLAUDECODE": "1"], path: "/bin"
        )
        #expect(environment["GIT_CONFIG_COUNT"] == "3")
        #expect(environment["GIT_CONFIG_KEY_0"] == "user.name")
        #expect(environment["GIT_CONFIG_KEY_1"] == "url.\(ReviewCommand.blockedPushScheme).pushInsteadOf")
        #expect(environment["GIT_CONFIG_KEY_2"] == "core.hooksPath")
        #expect(environment["CLAUDECODE"] == nil)
        #expect(environment["PATH"] == "/bin")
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
