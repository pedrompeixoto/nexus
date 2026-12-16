import Foundation
import Testing
@testable import Nexus

struct JSONValueTests {
    @Test func roundTripsAFileWrittenLikeJSONStringify() throws {
        let text = """
            {
              "model": "opus",
              "env": {
                "B_VAR": "2",
                "A_VAR": "1"
              },
              "permissions": {
                "allow": [
                  "Bash(git status)",
                  "Read(/Users/example/**)"
                ],
                "deny": []
              },
              "cleanupPeriodDays": 30,
              "ratio": 1.50,
              "big": 1e+21,
              "flags": [
                true,
                false,
                null
              ],
              "empty": {},
              "quote": "say \\"hi\\"\\n\\ttab \\\\ é 😀 \\u0001"
            }
            """
        let value = try JSONValue.parse(Data(text.utf8))
        #expect(value.formatted() == text)
    }

    @Test func keepsKeyOrderAndNumberText() throws {
        let value = try JSONValue.parse(Data(#"{"z":1.0,"a":{"y":2,"b":3},"m":-0.5e-3}"#.utf8))
        guard case let .object(members) = value else { Issue.record("Not an object"); return }
        #expect(members.map(\.key) == ["z", "a", "m"])
        #expect(value["z"] == .number("1.0"))
        #expect(value["m"] == .number("-0.5e-3"))
    }

    @Test func decodesEscapes() throws {
        let value = try JSONValue.parse(Data(#"["é😀\/"]"#.utf8))
        #expect(value == .array([.string("é😀/")]))
    }

    @Test(arguments: [
        "", "{", "{\"a\":1,}", "[1,]", "{\"a\" 1}", "// comment\n{}", "{\"a\":01}", "\"unterminated", "{} {}",
        "[\"tab\tinside\"]", "{\"a\":tru}", "[.5]",
    ])
    func rejectsMalformedJSON(text: String) {
        #expect(throws: JSONParseError.self) { try JSONValue.parse(Data(text.utf8)) }
    }

    @Test func rejectsDeepNesting() {
        let deep = String(repeating: "[", count: 1000) + String(repeating: "]", count: 1000)
        #expect(throws: JSONParseError.self) { try JSONValue.parse(Data(deep.utf8)) }
    }
}

struct ClaudeCodeHooksTests {
    let folder: URL
    let hooks: ClaudeCodeHooks

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        hooks = ClaudeCodeHooks(
            settingsURL: folder.appendingPathComponent(".claude/settings.json"),
            helperURL: URL(fileURLWithPath: "/Users/example/Library/Application Support/Nexus/nexus-hook")
        )
    }

    static let existing = """
        {
          "model": "opus",
          "env": {
            "EXAMPLE_FLAG": "1"
          },
          "hooks": {
            "PreToolUse": [
              {
                "matcher": "Bash",
                "hooks": [
                  {
                    "type": "command",
                    "command": "/Users/example/bin/check-bash.sh"
                  }
                ]
              }
            ],
            "PreCompact": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "echo compacting"
                  }
                ]
              }
            ]
          },
          "statusLine": {
            "type": "command",
            "command": "~/bin/status.sh"
          }
        }

        """

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: hooks.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: hooks.settingsURL)
    }

    private func read() throws -> String {
        try String(contentsOf: hooks.settingsURL, encoding: .utf8)
    }

    private func settings() throws -> JSONValue {
        try JSONValue.parse(Data(contentsOf: hooks.settingsURL))
    }

    @Test func commandQuotesTheHelperPathForTheShell() {
        #expect(hooks.command == "'/Users/example/Library/Application Support/Nexus/nexus-hook' claude-code")
        let odd = ClaudeCodeHooks(settingsURL: hooks.settingsURL, helperURL: URL(fileURLWithPath: "/Users/o'brien/nexus-hook"))
        #expect(odd.command == #"'/Users/o'\''brien/nexus-hook' claude-code"#)
    }

    @Test func connectKeepsEveryOtherKeyAndHookInOrder() throws {
        try write(Self.existing)
        #expect(try hooks.connection() == .notConnected)
        try hooks.connect()
        #expect(try hooks.connection() == .connected)

        let value = try settings()
        guard case let .object(root) = value, case let .object(events) = value["hooks"] else {
            Issue.record("Unexpected shape")
            return
        }
        #expect(root.map(\.key) == ["model", "env", "hooks", "statusLine"])
        #expect(value["env"] == (try JSONValue.parse(Data(Self.existing.utf8)))["env"])
        #expect(value["statusLine"]?["command"] == .string("~/bin/status.sh"))
        let added = ClaudeCodeAdapter.hookEvents.filter { $0 != "PreToolUse" }
        #expect(events.map(\.key) == ["PreToolUse", "PreCompact"] + added)

        let preToolUse = try #require(value["hooks"]?["PreToolUse"]?.arrayValue)
        #expect(preToolUse.count == 2)
        #expect(preToolUse[0]["matcher"] == .string("Bash"))
        #expect(preToolUse[1] == hooks.entry)
        #expect(value["hooks"]?["PreCompact"]?.arrayValue?.count == 1)
        for event in added {
            #expect(value["hooks"]?[event] == .array([hooks.entry]))
        }
    }

    @Test func connectIsIdempotent() throws {
        try write(Self.existing)
        try hooks.connect()
        let once = try read()
        try FileManager.default.removeItem(at: hooks.backupURL)
        try hooks.connect()
        #expect(try read() == once)
        #expect(!FileManager.default.fileExists(atPath: hooks.backupURL.path))
    }

    @Test func disconnectRemovesExactlyWhatConnectAdded() throws {
        try write(Self.existing)
        try hooks.connect()
        #expect(try hooks.disconnect())
        #expect(try read() == Self.existing)
        #expect(try hooks.connection() == .notConnected)
        #expect(try !hooks.disconnect())
    }

    @Test func disconnectKeepsOtherHandlersInAGroupWithNexus() throws {
        try write("""
            {
              "hooks": {
                "Stop": [
                  {
                    "hooks": [
                      {
                        "type": "command",
                        "command": "afplay /System/Library/Sounds/Glass.aiff"
                      },
                      {
                        "type": "command",
                        "command": "'/Users/example/Library/Application Support/Nexus/nexus-hook' claude-code",
                        "timeout": 2
                      }
                    ]
                  }
                ]
              }
            }

            """)
        #expect(try hooks.disconnect())
        #expect(try read() == """
            {
              "hooks": {
                "Stop": [
                  {
                    "hooks": [
                      {
                        "type": "command",
                        "command": "afplay /System/Library/Sounds/Glass.aiff"
                      }
                    ]
                  }
                ]
              }
            }

            """)
    }

    @Test func writesABackupOfTheFileFirst() throws {
        try write(Self.existing)
        try hooks.connect()
        #expect(try String(contentsOf: hooks.backupURL, encoding: .utf8) == Self.existing)
        let attributes = try FileManager.default.attributesOfItem(atPath: hooks.backupURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func connectCreatesAMissingFile() throws {
        #expect(try hooks.connection() == .notConnected)
        try hooks.connect()
        #expect(try hooks.connection() == .connected)
        guard case let .object(root) = try settings() else { Issue.record("Not an object"); return }
        #expect(root.map(\.key) == ["hooks"])
        #expect(!FileManager.default.fileExists(atPath: hooks.backupURL.path))
        #expect(try read().hasSuffix("}\n"))
    }

    @Test func refusesToChangeMalformedJSON() throws {
        let broken = "{\n  \"model\": \"opus\",\n}\n"
        try write(broken)
        #expect {
            try hooks.connect()
        } throws: { error in
            if case .invalidJSON = error as? HookSettingsError { true } else { false }
        }
        #expect(throws: HookSettingsError.self) { try hooks.disconnect() }
        #expect(throws: HookSettingsError.self) { try hooks.connection() }
        #expect(try read() == broken)
        #expect(!FileManager.default.fileExists(atPath: hooks.backupURL.path))
    }

    @Test func refusesUnexpectedShapes() throws {
        for text in ["[]", "{\"hooks\": []}", "{\"hooks\": {\"Stop\": {}}}"] {
            try write(text)
            #expect(throws: HookSettingsError.self) { try hooks.connect() }
            #expect(try read() == text)
        }
    }

    @Test func repairsAPartialConnection() throws {
        try write(Self.existing)
        try hooks.connect()
        guard case var .object(root) = try settings(), let index = root.firstIndex(where: { $0.key == "hooks" }),
              case var .object(events) = root[index].value
        else { Issue.record("Unexpected shape"); return }
        events.removeAll { $0.key == "Notification" }
        root[index].value = .object(events)
        try write(JSONValue.object(root).formatted() + "\n")
        #expect(try hooks.connection() == .partlyConnected)

        try hooks.connect()
        #expect(try hooks.connection() == .connected)
        #expect(try settings()["hooks"]?["Stop"]?.arrayValue?.count == 1)
    }

    @Test func keepsTheFilesPermissionsAndMissingFinalNewline() throws {
        try write("{\"model\": \"opus\"}")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hooks.settingsURL.path)
        try hooks.connect()
        let attributes = try FileManager.default.attributesOfItem(atPath: hooks.settingsURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try read().hasSuffix("}"))
    }

    @Test func writesThroughASymlinkedSettingsFile() throws {
        let dotfiles = folder.appendingPathComponent("dotfiles/claude-settings.json")
        try FileManager.default.createDirectory(at: dotfiles.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.existing.utf8).write(to: dotfiles)
        try FileManager.default.createDirectory(at: hooks.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: hooks.settingsURL, withDestinationURL: dotfiles)

        try hooks.connect()
        let link = try FileManager.default.destinationOfSymbolicLink(atPath: hooks.settingsURL.path)
        #expect(link == dotfiles.path)
        #expect(try hooks.connection() == .connected)
        #expect(try String(contentsOf: dotfiles, encoding: .utf8).contains("nexus-hook"))
    }
}

struct HookHelperInstallerTests {
    @Test func installsAndRefreshesTheHelper() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundled = folder.appendingPathComponent("bundled")
        try Data("v1".utf8).write(to: bundled)
        let installer = HookHelperInstaller(bundled: bundled, installed: folder.appendingPathComponent("Nexus/nexus-hook"))

        installer.refreshIfInstalled()
        #expect(!installer.isInstalled)
        try installer.install()
        #expect(installer.isInstalled)

        try Data("v2".utf8).write(to: bundled)
        installer.refreshIfInstalled()
        #expect(try Data(contentsOf: installer.installed) == Data("v2".utf8))
    }
}
