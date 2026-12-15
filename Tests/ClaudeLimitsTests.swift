import Foundation
import Testing
@testable import MeterCore

private let observedAt = Date(timeIntervalSince1970: 1_767_268_800)
private let timestamp = Int(observedAt.timeIntervalSince1970)

private final class ClaudeFixture: Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var folder: URL { root.appendingPathComponent("Library/Application Support/dev.agentmeter.mac") }
    var file: URL { folder.appendingPathComponent("claude-limits-v1.json") }

    func record(_ windows: String, after seconds: Int = 0) throws {
        let status = """
            {"session_id":"private-example","workspace":{"current_dir":"private-example"},
             "rate_limits":{\(windows),"spend_limit":{"used_percentage":91}}}
            """
        try ClaudeLimits.record(Data(status.utf8), at: observedAt.addingTimeInterval(Double(seconds)), home: root)
    }

    func read(after seconds: Int = 0) -> [Quota] {
        ClaudeLimits.read(at: observedAt.addingTimeInterval(Double(seconds)), home: root)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private func window(_ key: String, _ percent: String, _ reset: Int = timestamp + 600) -> String {
    #""\#(key)":{"used_percentage":\#(percent),"resets_at":\#(reset),"extra":"private-example"}"#
}

@Test func claudeQuotaOnlyScanAndExpiration() async throws {
    let env = ClaudeFixture()
    let scanner = UsageScanner(home: env.root)
    let before = await scanner.scan(at: observedAt)
    #expect(before.quotas.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: env.folder.path))
    try env.record(window("five_hour", "10.5") + "," + window("seven_day", "0", timestamp + 604_800))
    let summary = await scanner.scan(at: observedAt)
    #expect(summary.quotas == [
        Quota(agent: .claude, minutes: 300, used: 10.5, reset: observedAt.addingTimeInterval(600), observed: observedAt),
        Quota(agent: .claude, minutes: 10_080, used: 0, reset: observedAt.addingTimeInterval(604_800), observed: observedAt)
    ])
    #expect(summary.week.tokens.total == 0)
    #expect(summary.found.isEmpty)
    #expect(!summary.incomplete)
    let later = await scanner.scan(at: observedAt.addingTimeInterval(600))
    #expect(later.quotas.map(\.minutes) == [10_080])
    let expired = await scanner.scan(at: observedAt.addingTimeInterval(604_800))
    #expect(expired.quotas.isEmpty)
}

@Test func claudeCacheContainsOnlyQuotasWithPrivatePermissions() throws {
    let env = ClaudeFixture()
    let fm = FileManager.default
    try fm.createDirectory(at: env.folder, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: env.folder.path)
    try env.record(window("seven_day", "100"))
    let serialized = try JSONSerialization.jsonObject(with: Data(contentsOf: env.file))
    let quotas = try #require(serialized as? [[String: Any]])
    #expect(quotas.count == 1)
    #expect(Set(quotas[0].keys) == ["agent", "minutes", "used", "reset", "observed"])
    #expect(quotas[0]["agent"] as? String == "Claude")
    #expect(env.read().map(\.used) == [100])
    let folder = try fm.attributesOfItem(atPath: env.folder.path)
    let file = try fm.attributesOfItem(atPath: env.file.path)
    #expect(folder[.posixPermissions] as? Int == 0o700)
    #expect(file[.posixPermissions] as? Int == 0o600)
    #expect(try fm.contentsOfDirectory(atPath: env.folder.path) == [env.file.lastPathComponent])
}

@Test func claudeAndCodexWeeklyLimitsCoexistInWidgetSummary() async throws {
    let env = ClaudeFixture()
    let file = env.root.appendingPathComponent(".codex/sessions/example.jsonl")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let row = #"{"type":"event_msg","timestamp":"2026-01-01T11:55:00Z","payload":{"type":"token_count","rate_limits":{"secondary":{"window_minutes":10080,"used_percent":16,"resets_at":\#(timestamp + 86_400)}}}}"#
    try Data((row + "\n").utf8).write(to: file)
    try env.record(window("seven_day", "72"))
    let scanner = UsageScanner(home: env.root)
    let summary = await scanner.scan(at: observedAt)
    let output = env.folder.appendingPathComponent("summary-v1.json")
    try SummaryFile.write(summary, to: output)
    let saved = try #require(SummaryFile.read(from: output))
    #expect(saved.windows(.codex, at: observedAt).map(\.used) == [16])
    #expect(saved.windows(.claude, at: observedAt).map(\.used) == [72])
    #expect(saved.week.tokens.total == 0)
    #expect(!saved.incomplete)
}

@Test func claudeInvalidOrMissingWindowsDoNotReplaceValidData() throws {
    let env = ClaudeFixture()
    for status in ["", "{", "{}", "null", #"{"rate_limits":null}"#, #"{"rate_limits":[]}"#] {
        try ClaudeLimits.record(Data(status.utf8), at: observedAt, home: env.root)
    }
    for percent in ["-1", "101", "false", "true", "null", #""37""#] {
        try env.record(window("seven_day", percent))
    }
    try env.record(window("seven_day", "32", timestamp))
    try env.record(window("five_hour", "44", timestamp + 86_400))
    try env.record(window("seven_day", "54", (timestamp + 600) * 1000))
    try env.record(#""seven_day":{"used_percentage":1,"resets_at":\#(timestamp + 30).5}"#)
    try env.record(window("seven_day_opus", "20"))
    #expect(!FileManager.default.fileExists(atPath: env.file.path))

    let both = window("five_hour", "20") + "," + window("seven_day", "40")
    try env.record(both)
    try env.record(both)
    try env.record(window("five_hour", "30") + "," + window("seven_day", "true"), after: 10)
    try env.record(window("five_hour", "26"), after: 5)
    try ClaudeLimits.record(Data("{}".utf8), at: observedAt.addingTimeInterval(15), home: env.root)
    let snapshot = env.read(after: 15)
    #expect(snapshot.map(\.used) == [30, 40])
    #expect(snapshot.map(\.observed) == [observedAt.addingTimeInterval(10), observedAt])
}

@Test func claudeSizeLimitAndCacheValidation() throws {
    let env = ClaudeFixture()
    let body = Data(#"{"rate_limits":{\#(window("seven_day", "70"))}}"#.utf8)
    let exact = body + Data(repeating: 0x20, count: 1_048_576 - body.count)
    try ClaudeLimits.record(exact + Data([0x20]), at: observedAt, home: env.root)
    #expect(env.read().isEmpty)
    try ClaudeLimits.record(exact, at: observedAt, home: env.root)
    #expect(env.read().map(\.used) == [70])
    var other = try #require(env.read().first)
    other.agent = .codex
    try JSONEncoder().encode([other]).write(to: env.file)
    #expect(env.read().isEmpty)
    try Data("broken".utf8).write(to: env.file)
    #expect(env.read().isEmpty)
    try env.record(window("five_hour", "65"))
    #expect(env.read().map(\.used) == [65])
}

@Test func concurrentClaudeWritersKeepNewestSampleOfEachWindow() async throws {
    let env = ClaudeFixture()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for i in 0..<16 {
            group.addTask {
                try env.record(window(i.isMultiple(of: 2) ? "five_hour" : "seven_day", "\(i)"), after: i)
            }
        }
        try await group.waitForAll()
    }
    #expect(env.read(after: 16).map(\.used) == [14, 15])
}

@Test func clearingClaudeLimitsLeavesSummaryAndOtherFilesAlone() throws {
    let env = ClaudeFixture()
    let fm = FileManager.default
    try ClaudeLimits.clear(home: env.root)
    #expect(!fm.fileExists(atPath: env.root.path))
    try env.record(window("seven_day", "23"))
    let summary = env.folder.appendingPathComponent("summary-v1.json")
    let bytes = Data("summary".utf8)
    try bytes.write(to: summary)
    try ClaudeLimits.clear(home: env.root)
    try ClaudeLimits.clear(home: env.root)
    #expect(!fm.fileExists(atPath: env.file.path))
    #expect(env.read().isEmpty)
    #expect(try Data(contentsOf: summary) == bytes)
}

@Test func claudeCacheRefusesSymlinksAndNonRegularFiles() throws {
    let env = ClaudeFixture()
    let fm = FileManager.default
    let outside = env.root.appendingPathComponent("other")
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    try fm.createDirectory(at: env.folder.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: env.folder, withDestinationURL: outside)
    #expect(throws: CocoaError.self) { try env.record(window("five_hour", "33")) }
    #expect(throws: CocoaError.self) { try ClaudeLimits.clear(home: env.root) }
    #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    try fm.removeItem(at: env.folder)
    try env.record(window("five_hour", "33"))
    let saved = outside.appendingPathComponent("saved")
    try fm.moveItem(at: env.file, to: saved)
    try fm.createSymbolicLink(at: env.file, withDestinationURL: saved)
    #expect(env.read().isEmpty)
    #expect(throws: CocoaError.self) { try env.record(window("five_hour", "44")) }
    #expect(throws: CocoaError.self) { try ClaudeLimits.clear(home: env.root) }
    try fm.removeItem(at: env.file)
    try fm.createDirectory(at: env.file, withIntermediateDirectories: false)
    #expect(env.read().isEmpty)
    #expect(throws: CocoaError.self) { try env.record(window("five_hour", "44")) }
    #expect(throws: CocoaError.self) { try ClaudeLimits.clear(home: env.root) }
}
