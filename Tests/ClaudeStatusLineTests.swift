import Foundation
import Testing
@testable import MeterCore

@Suite struct ClaudeStatusLineTests {
    // All data is synthetic. No real status line, Claude session or home directory is used.
    @Test(arguments: [false, true])
    func handlesQuotaAndOptionalPassThrough(forward: Bool) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let json = """
            {"session_id":"discard-me","workspace":{"current_dir":"demo"},"rate_limits":{
              "five_hour":{"used_percentage":0,"resets_at":\(reset)},
              "seven_day":{"used_percentage":37.6,"resets_at":\(reset)}}}
            """
        let input = Data((json + "\r\n").utf8)
        let output = try run(input, home: home, forward: forward)
        #expect(output == (forward ? input : Data()))
        let result = await UsageScanner(home: home).scan()
        let file = home.appendingPathComponent("widget.json")
        try SummaryFile.write(result, to: file)
        let widget = try #require(SummaryFile.read(from: file))
        let windows = widget.windows(.claude, at: result.updated)
        #expect(windows.map(\.minutes) == [300, 10_080])
        #expect(windows.map(\.percent) == [0, 38])
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("discard-me"))
    }

    @Test func passThroughSurvivesOversizedAndInvalidInput() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let reset = Int(Date().timeIntervalSince1970) + 60
        let valid = Data(#"{"rate_limits":{"seven_day":{"used_percentage":10,"resets_at":\#(reset)}}}"#.utf8)
        for bytes in [Data([255, 0, 3]), valid + Data(repeating: 32, count: 1_048_576)] {
            let output = try run(bytes, home: home, forward: true)
            #expect(output == bytes)
        }
        let afterDisconnect = try run(valid, home: home, forward: true, linked: false)
        #expect(afterDisconnect == valid)
        #expect(ClaudeLimits.read(home: home).isEmpty)
    }

    private func run(_ data: Data, home: URL, forward: Bool, linked: Bool = true) throws -> Data {
        let input = home.appendingPathComponent("in")
        let output = home.appendingPathComponent("out")
        try data.write(to: input)
        try Data().write(to: output)
        let reader = try FileHandle(forReadingFrom: input)
        let writer = try FileHandle(forWritingTo: output)
        defer { try? reader.close(); try? writer.close() }
        ClaudeStatusLine.consume(input: reader, forwardingTo: forward ? writer : nil, home: home, isLinked: { linked })
        return try Data(contentsOf: output)
    }
}
