import Foundation
import Testing
@testable import MeterCore

@Test func sampleTime() {
    #expect(Date.sampleTime("2026-01-01T00:00:00.000Z") == Date.sampleTime("2026-01-01T00:00:00Z"))
    #expect(Date.sampleTime("2026-01-01T00:00:00Z") != nil)
}

private let fixed = Date(timeIntervalSince1970: 1_767_268_800) // 2026-01-01 noon UTC
private let utc: Calendar = {
    var result = Calendar(identifier: .gregorian)
    result.timeZone = TimeZone(secondsFromGMT: 0)!
    return result
}()

private final class Sandbox {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var codex: URL { root.appendingPathComponent(".codex/sessions/day/a.jsonl") }
    var claude: URL { root.appendingPathComponent(".claude/projects/example/b.jsonl") }
    var scanner: UsageScanner { UsageScanner(home: root) }

    func put(_ rows: String, into path: URL) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rows.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: path.path)
    }

    func append(_ text: String, into path: URL) throws {
        let handle = try FileHandle(forWritingTo: path)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private func codex(_ total: Int = 15, time: String = "2026-01-01T10:00:00Z") -> String {
    """
    {"type":"event_msg","timestamp":"\(time)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\(total)},"last_token_usage":{"input_tokens":12,"cached_input_tokens":9,"output_tokens":3,"reasoning_output_tokens":2}},"rate_limits":{"limit_id":"codex","primary":{"window_minutes":300,"used_percent":27,"resets_at":\(Int(fixed.timeIntervalSince1970)+1800)},"secondary":{"window_minutes":10080,"used_percent":52,"resets_at":\(Int(fixed.timeIntervalSince1970)+86400)}}}}
    """ + "\n"
}

private func claude(_ output: Int = 5) -> String {
    """
    {"type":"assistant","timestamp":"2026-01-01T10:00:00Z","message":{"id":"fixture-id","content":"example-body","usage":{"input_tokens":3,"cache_creation_input_tokens":12,"cache_read_input_tokens":50,"output_tokens":\(output)}}}
    """ + "\n"
}

@Test func noDataIsNotFabricated() async {
    let result = await Sandbox().scanner.scan(at: fixed, calendar: utc)
    #expect(result.found.isEmpty)
    #expect(result.days.count == 7)
    #expect(result.week.tokens.total == 0)
    #expect(result.quotas.isEmpty)
}

@Test func codexDedupAndBuckets() async throws {
    let env = Sandbox()
    try env.put(codex() + codex(15, time:"2026-01-01T10:01:00Z") + codex(30), into: env.codex)
    try env.put(codex(), into: env.root.appendingPathComponent(".codex/archived_sessions/b.jsonl"))
    let summary = await env.scanner.scan(at: fixed, calendar: utc)
    #expect(summary.today.codex == Tokens(input: 6, cached: 18, output: 6))
    #expect(summary.found == [.codex])
    #expect(summary.quotas.map(\.percent) == [27, 52])
    #expect(summary.windows(.codex, at:fixed.addingTimeInterval(1800)).map(\.percent) == [52])
    #expect(summary.windows(.codex, at:fixed.addingTimeInterval(86400)).isEmpty)
}

@Test func dedupAcrossClaudeContentAndFiles() async throws {
    let env = Sandbox()
    try env.put(claude() + claude(10) + claude(), into: env.claude)
    try env.put(claude(10), into: env.claude.deletingLastPathComponent().appendingPathComponent("nested/c.jsonl"))
    let result = await env.scanner.scan(at: fixed, calendar: utc)
    #expect(result.today.claude == Tokens(input:15, cached:50, output:10))
    #expect(result.today.tokens.total == 75)
    #expect(result.quotas.isEmpty)
}

@Test func growingAndReplacedFile() async throws {
    let env = Sandbox(), next = codex(30)
    let reader = env.scanner
    try env.put(codex() + next.prefix(33), into: env.codex)
    let partial = await reader.scan(at: fixed, calendar: utc)
    #expect(partial.today.codex.total == 15)
    try env.append(String(next.dropFirst(33)), into: env.codex)
    let complete = await reader.scan(at: fixed, calendar: utc)
    #expect(complete.today.codex.total == 30)
    let duplicate = await reader.scan(at: fixed, calendar: utc)
    #expect(duplicate == complete)
    try env.put(codex(45), into: env.codex)
    let replaced = await reader.scan(at: fixed, calendar: utc)
    #expect(replaced.today.codex.total == 15)
    try FileManager.default.removeItem(at: env.codex)
    let removed = await reader.scan(at: fixed, calendar: utc)
    #expect(removed.week.tokens.total == 0)
}

@Test func localDayBoundaryAndStaleness() async throws {
    let env = Sandbox()
    try env.put(codex(10, time:"2025-12-25T23:59:59Z") + codex(25, time:"2025-12-31T18:00:00Z") + codex(40), into: env.codex)
    let scanner = env.scanner
    let a = await scanner.scan(at: fixed, calendar: utc)
    #expect(a.today.codex.total == 15)
    #expect(a.week.codex.total == 30)
    #expect(a.isCurrent(at:fixed,calendar:utc))
    #expect(!a.isCurrent(at:fixed.addingTimeInterval(901),calendar:utc))
    var seoul = utc
    seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
    let b = await scanner.scan(at: fixed, calendar: seoul)
    #expect(b.today.codex.total == 30)
    #expect(b.week.codex.total == 45)
}

@Test func corruptRowAndChunkBoundary() async throws {
    let env = Sandbox()
    let padding = String(repeating: " ", count: 512 * 1024 - 2)
    try env.put(padding + codex() + "{\"token_count\":bad}\n" + codex(30), into: env.codex)
    let result = await env.scanner.scan(at: fixed, calendar: utc)
    #expect(result.incomplete)
    #expect(result.today.codex.total == 30)
}

@Test func summaryExcludesIdentifiersAndContent() async throws {
    let env = Sandbox()
    try env.put(claude(), into: env.claude)
    let summary = await env.scanner.scan(at: fixed, calendar: utc)
    let destination = env.root.appendingPathComponent("summary.json")
    try SummaryFile.write(summary, to: destination)
    let serialized = try String(contentsOf: destination, encoding: .utf8)
    #expect(!serialized.contains("fixture-id"))
    #expect(!serialized.contains("example-body"))
    #expect(!serialized.contains(env.root.path))
    #expect(SummaryFile.read(from: destination) == summary)
    try env.put("{}", into: destination)
    #expect(SummaryFile.read(from: destination) == nil)
}

@Test func summaryConfinedToOwner() throws {
    let env = Sandbox()
    let folder = env.root.appendingPathComponent("dev.agentmeter.mac")
    let output = folder.appendingPathComponent("summary-v1.json")
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    try SummaryFile.write(.empty(at: fixed), to: output)
    let dir = try fm.attributesOfItem(atPath: folder.path)
    let file = try fm.attributesOfItem(atPath: output.path)
    #expect(dir[.posixPermissions] as? Int == 0o700)
    #expect(file[.posixPermissions] as? Int == 0o600)
}

@Test func limitsAndInvalidSummary() throws {
    let env = Sandbox()
    let file = env.root.appendingPathComponent("summary.json")
    var summary = Summary.empty(at: fixed, calendar: utc)
    let sample = Quota(agent: .codex, minutes: 300, used: 13, reset: fixed.addingTimeInterval(3600), observed: fixed)
    var invalid = sample
    invalid.used = 101
    #expect(!invalid.valid(at: fixed))
    invalid.used = 10
    invalid.minutes = 45
    #expect(!invalid.valid(at: fixed))
    summary.merge([invalid, sample], at: fixed)
    #expect(summary.quotas == [sample])
    summary.days[0].claude.output = -1
    try SummaryFile.write(summary, to: file)
    #expect(SummaryFile.read(from: file) == nil)
    try env.put(String(repeating: " ", count: 33_000), into: file)
    #expect(SummaryFile.read(from: file) == nil)
}
