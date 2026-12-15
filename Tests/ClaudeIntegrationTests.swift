import Foundation
import Testing
@testable import MeterCore

private final class StatusLineFixture {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    var settings: URL { root.appendingPathComponent("settings.json") }
    var executable: URL { root.appendingPathComponent("Meter's $App") }
    var integration: ClaudeIntegration { ClaudeIntegration(settings: settings, executable: executable) }

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        // Mirror the CLI modes and record only which mode ran. No real Claude settings or app involved.
        let script = #"""
        #!/bin/sh
        printf '%s\n' "$1" >> calls
        case "$1" in
          --claude-statusline-pass) /bin/cat ;;
          --claude-statusline) /bin/cat >/dev/null ;;
          *) exit 99 ;;
        esac
        """#
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func save(_ object: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: settings, options: .atomic)
    }

    func read() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
    }

    func run(input: Data) throws -> (output: Data, status: Int32) {
        let line = try #require(read()["statusLine"] as? [String: Any])
        let command = try #require(line["command"] as? String)
        let shell = Process()
        shell.currentDirectoryURL = root
        shell.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", command]
        let stdin = Pipe(), stdout = Pipe()
        shell.standardInput = stdin
        shell.standardOutput = stdout
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        try shell.run()
        let output = try stdout.fileHandleForReading.readToEnd() ?? Data()
        shell.waitUntilExit()
        return (output, shell.terminationStatus)
    }

    func calls() throws -> String {
        try String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)
    }
}

@Suite struct ClaudeIntegrationTests {
    private let input = Data(" {\"sample\":\"한글 $ & '\"}\r\n\n".utf8)

    @Test func preservesOriginalInputOutputExitCodeAndSettings() throws {
        let fixture = try StatusLineFixture()
        let command = "printf 'original:'\n/bin/cat\nexit 17 # end"
        let original: [String: Any] = [
            "theme": "dark",
            "statusLine": ["type": "command", "command": command, "padding": 2, "refreshInterval": 10]
        ]
        try fixture.save(original)
        let integration = fixture.integration
        #expect(!integration.isLinked)
        try integration.setLinked(true)
        #expect(integration.isLinked)
        let installed = try Data(contentsOf: fixture.settings)
        try integration.setLinked(true)
        #expect(try Data(contentsOf: fixture.settings) == installed)
        let line = try #require(fixture.read()["statusLine"] as? [String: Any])
        #expect(line["refreshInterval"] as? Int == 10)
        #expect(line["padding"] as? Int == 2)
        let result = try fixture.run(input: input)
        #expect(try fixture.calls() == "--claude-statusline-pass\n")
        #expect(result.output == Data("original:".utf8) + input)
        #expect(result.status == 17)

        try integration.setLinked(false)
        #expect(!integration.isLinked)
        #expect(try (fixture.read() as NSDictionary).isEqual(to: original))
    }

    @Test func standaloneCommandKeepsRawInputPrivate() throws {
        let fixture = try StatusLineFixture()
        let integration = fixture.integration
        try integration.setLinked(true)
        #expect(integration.isLinked)
        let result = try fixture.run(input: input)
        #expect(result.status == 0)
        #expect(result.output.isEmpty)
        #expect(try fixture.calls() == "--claude-statusline\n")
        var changed = try fixture.read()
        changed["theme"] = "light"
        try fixture.save(changed)
        try integration.setLinked(false)
        #expect(try fixture.read()["statusLine"] == nil)
        #expect(try fixture.read()["theme"] as? String == "light")
    }

    @Test func missingAppKeepsTheOriginalStatusLineWorking() throws {
        let fixture = try StatusLineFixture()
        try fixture.save(["statusLine": ["type": "command", "command": "/bin/cat"]])
        try fixture.integration.setLinked(true)
        try FileManager.default.removeItem(at: fixture.executable)
        let result = try fixture.run(input: input)
        #expect(result.output == input)
        #expect(result.status == 0)
    }

    @Test func onlyEditsTheDirectCommandValue() throws {
        let fixture = try StatusLineFixture()
        let original = Data(#"""
        {
          "plugin:setting": [{"command":"nested, } ] \"quoted\"", "statusLine": {"command":"other"}}],
          "statusLine" : { "nested": {"command":"ignore \\"}, "type":"command", "command" : "printf initial"  },
          "extra": { "large" : 12345678901234567890, "escaped": "\u002F" }
        }
        """#.utf8)
        let token = try #require(original.range(of: Data(#""printf initial""#.utf8)))
        try original.write(to: fixture.settings)
        try fixture.integration.setLinked(true)
        #expect(fixture.integration.isLinked)
        let linked = try Data(contentsOf: fixture.settings)
        #expect(linked.starts(with: original[..<token.lowerBound]))
        let suffix = original[token.upperBound...]
        #expect(linked.suffix(suffix.count) == suffix)
        try fixture.integration.setLinked(false)
        #expect(try Data(contentsOf: fixture.settings) == original)
    }

    @Test func userReplacementIsNeverRolledBack() throws {
        let fixture = try StatusLineFixture()
        let integration = fixture.integration
        try fixture.save(["statusLine": ["type": "command", "command": "printf first"]])
        try integration.setLinked(true)
        var edited = try fixture.read()
        edited["statusLine"] = ["type": "command", "command": "printf replacement"]
        try fixture.save(edited)
        #expect(!integration.isLinked)
        try? integration.setLinked(false)
        #expect(try (fixture.read() as NSDictionary).isEqual(to: edited))
    }

    @Test(arguments: [
        "{", "[]", #"{"statusLine":false}"#, #"{"statusLine":null}"#,
        #"{"disableAllHooks":true}"#, #"{"allowManagedHooksOnly":true}"#,
        #"{"statusLine":{"type":"other","command":"printf x"}}"#,
        #"{"statusLine":{"type":"command","command":"printf x","shell":"powershell"}}"#,
        #"{"statusLine":{"type":"command","command":"printf x","command":"printf y"}}"#,
        #"{"statusLine":{"type":"command"}}"#, #"{"statusLine":{"type":"command","command":12}}"#
    ])
    func rejectsMalformedOrRestrictedSettings(_ text: String) throws {
        let fixture = try StatusLineFixture()
        let bytes = Data(text.utf8)
        try bytes.write(to: fixture.settings)
        #expect(throws: (any Error).self) { try fixture.integration.setLinked(true) }
        #expect(try Data(contentsOf: fixture.settings) == bytes)
    }

    @Test func neverFollowsOrReplacesSettingsSymlink() throws {
        let fixture = try StatusLineFixture()
        let target = fixture.root.appendingPathComponent("target.json")
        let bytes = Data("{}".utf8)
        try bytes.write(to: target)
        try FileManager.default.createSymbolicLink(at: fixture.settings, withDestinationURL: target)
        #expect(throws: (any Error).self) { try fixture.integration.setLinked(true) }
        #expect(try Data(contentsOf: target) == bytes)
        #expect(try fixture.settings.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }

    @Test func preservesPermissionsAndSkipsReadOnlySettings() throws {
        let fixture = try StatusLineFixture()
        try fixture.save(["theme": "light"])
        let manager = FileManager.default
        for mode in [0o640, 0o400] {
            try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: fixture.settings.path)
            if mode == 0o400 {
                #expect(throws: (any Error).self) { try fixture.integration.setLinked(true) }
            } else {
                try fixture.integration.setLinked(true)
                try fixture.integration.setLinked(false)
            }
            let attributes = try manager.attributesOfItem(atPath: fixture.settings.path)
            #expect(attributes[.posixPermissions] as? Int == mode)
        }
    }

    @Test func rejectsSettingsThatWouldBecomeTooLargeToRestore() throws {
        let fixture = try StatusLineFixture()
        let bytes = Data("{}".utf8) + Data(repeating: 32, count: 4_194_300)
        try bytes.write(to: fixture.settings)
        #expect(throws: (any Error).self) { try fixture.integration.setLinked(true) }
        #expect(try Data(contentsOf: fixture.settings) == bytes)
    }
}
