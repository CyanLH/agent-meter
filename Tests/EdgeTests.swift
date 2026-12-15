import Foundation
import Testing
@testable import MeterCore

private let now = Date(timeIntervalSince1970: 1_767_268_800) // 2026-01-01 noon UTC
private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private final class Fixtures {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var codex: URL { root.appendingPathComponent(".codex/sessions/active.jsonl") }
    var archived: URL { root.appendingPathComponent(".codex/archived_sessions/archive.jsonl") }
    var claude: URL { root.appendingPathComponent(".claude/projects/example.jsonl") }
    var scanner: UsageScanner { UsageScanner(home: root) }

    func write(_ text: String, to path: URL, modified: Date? = nil) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path, options: .atomic)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: path.path)
        }
    }

    func grow(_ path: URL, with text: String, truncate: Bool = false) throws {
        let stream = try FileHandle(forWritingTo: path)
        defer { try? stream.close() }
        if truncate { try stream.truncate(atOffset: 0) }
        try stream.seekToEnd()
        try stream.write(contentsOf: Data(text.utf8))
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private func session(_ id: String) -> String {
    #"{"type":"session_meta","payload":{"id":"\#(id)"}}"# + "\n"
}

private func tokenCount(_ total: Int, at stamp: String = "2026-01-01T10:00:00Z", input: String = "8") -> String {
    #"{"type":"event_msg","timestamp":"\#(stamp)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(total)},"last_token_usage":{"input_tokens":\#(input),"cached_input_tokens":3,"output_tokens":2}}}}"# + "\n"
}

private func quota(_ percent: String, at stamp: String, reset: Int, limitID: String = #""codex""#) -> String {
    #"{"type":"event_msg","timestamp":"\#(stamp)","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":\#(limitID),"primary":{"window_minutes":300,"used_percent":\#(percent),"resets_at":\#(reset)}}}}"# + "\n"
}

@Test func codexSessionDuplicatesDoNotMergeIndependentSessions() async throws {
    let fixture = Fixtures()
    try fixture.write(session("fixture-a") + tokenCount(10), to: fixture.codex)
    try fixture.write(session("fixture-a") + tokenCount(10, at: "2026-01-01T10:00:01Z"), to: fixture.archived)
    let second = fixture.codex.deletingLastPathComponent().appendingPathComponent("second.jsonl")
    try fixture.write(session("fixture-b") + tokenCount(10), to: second)

    let result = await fixture.scanner.scan(at: now, calendar: utc)
    #expect(result.today.codex == Tokens(input: 10, cached: 6, output: 4))
    #expect(!result.incomplete)
}

@Test func invalidTokenRowDoesNotConsumeTheCumulativeDedupKey() async throws {
    let fixture = Fixtures()
    try fixture.write(tokenCount(10, input: "true") + tokenCount(10) + tokenCount(20, at: "bad-time")
                      + tokenCount(20), to: fixture.codex)
    let result = await fixture.scanner.scan(at: now, calendar: utc)
    #expect(result.today.codex.total == 20)
    #expect(result.incomplete)
}

@Test func splitRowsAdvanceTheByteCursorBeforeTheNewline() throws {
    let fixture = Fixtures()
    let row = tokenCount(10).dropLast()
    let first = String(row.prefix(57))
    try fixture.write(first, to: fixture.codex)
    var reader = LogReader(agent: .codex)
    try reader.update(fixture.codex, since: .distantPast, at: now)
    #expect(reader.offset == UInt64(first.utf8.count))
    #expect(reader.events.isEmpty)

    try fixture.grow(fixture.codex, with: String(row.dropFirst(57)))
    try reader.update(fixture.codex, since: .distantPast, at: now)
    #expect(reader.offset == UInt64(row.utf8.count))
    #expect(reader.events.isEmpty)
    #expect(!reader.incomplete)

    try fixture.grow(fixture.codex, with: "\r\n" + tokenCount(20))
    try reader.update(fixture.codex, since: .distantPast, at: now)
    try reader.update(fixture.codex, since: .distantPast, at: now)
    #expect(reader.events.map(\.tokens.total) == [10, 10])
}

@Test func truncationAndRegrowthOfTheSameFileInvalidatesCachedUsage() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    try fixture.write(session("fixture-a") + tokenCount(10) + tokenCount(20), to: fixture.codex)
    let before = await scanner.scan(at: now, calendar: utc)
    #expect(before.today.codex.total == 20)

    let padding = String(repeating: " ", count: 1024)
    try fixture.grow(fixture.codex, with: session("fixture-b") + padding + tokenCount(30), truncate: true)
    let after = await scanner.scan(at: now, calendar: utc)
    #expect(after.today.codex.total == 10)
    #expect(!after.incomplete)
}

@Test func sameSizeRewriteWithRestoredModificationTimeInvalidatesCachedUsage() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    let original = tokenCount(10, input: "8")
    let rewritten = tokenCount(10, input: "5")
    #expect(original.utf8.count == rewritten.utf8.count)
    try fixture.write(original, to: fixture.codex, modified: now)
    let before = await scanner.scan(at: now, calendar: utc)
    #expect(before.today.codex.total == 10)

    try fixture.grow(fixture.codex, with: rewritten, truncate: true)
    try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: fixture.codex.path)
    let after = await scanner.scan(at: now, calendar: utc)
    #expect(after.today.codex.total == 7)
    #expect(!after.incomplete)
}

@Test func calendarWindowUsesEventTimesEvenWithAnOldFileTimestamp() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    let records = tokenCount(10, at: "2025-12-25T15:00:00Z") + tokenCount(20, at: "2025-12-31T15:30:00Z")
        + tokenCount(30, at: "2026-01-01T21:30:00+09:00")
    try fixture.write(records, to: fixture.codex, modified: now.addingTimeInterval(-30 * 86_400))
    var seoul = utc
    seoul.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))

    let initial = await scanner.scan(at: now, calendar: utc)
    #expect(initial.week.codex.total == 10)
    #expect(initial.today.codex.total == 0)
    let local = await scanner.scan(at: now, calendar: seoul)
    #expect(local.week.codex.total == 20)
    #expect(local.today.codex.total == 10)
    let later = await scanner.scan(at: now.addingTimeInterval(86_400), calendar: seoul)
    #expect(later.week.codex.total == 20)
    #expect(later.today.codex.total == 0)
    let back = await scanner.scan(at: now, calendar: seoul)
    #expect(back == local)
}

@Test func longRowsRespectTheExactLimitAndRecoverAtTheNextNewline() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    let maximum = 8 * 1024 * 1024
    let allowed = tokenCount(10)
    let over = tokenCount(20)
    let ignored = #"{"type":"tool_result","output":"example"}"#
    let prefix = String(repeating: " ", count: maximum - allowed.utf8.count + 1)
    try fixture.write(String(repeating: " ", count: maximum) + ignored + "\n" + prefix + allowed, to: fixture.codex)
    let first = await scanner.scan(at: now, calendar: utc)
    #expect(first.today.codex.total == 10)
    #expect(!first.incomplete)

    try fixture.grow(fixture.codex, with: String(repeating: " ", count: maximum - over.utf8.count + 2) + over + tokenCount(30))
    let second = await scanner.scan(at: now, calendar: utc)
    #expect(second.today.codex.total == 20)
    #expect(second.incomplete)
}

@Test func oversizedRowsDetectAMarkerSplitAcrossScans() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    let row = tokenCount(10)
    let split = try #require(row.range(of: "token_")).upperBound
    try fixture.write(String(repeating: " ", count: 8 * 1024 * 1024) + row[..<split], to: fixture.codex)
    let partial = await scanner.scan(at: now, calendar: utc)
    #expect(!partial.incomplete)

    try fixture.grow(fixture.codex, with: String(row[split...]) + tokenCount(20))
    let complete = await scanner.scan(at: now, calendar: utc)
    #expect(complete.incomplete)
    #expect(complete.today.codex.total == 10)
}

@Test func quotaUsesEligibleAccountSamplesAsTimeAdvancesAndRewinds() async throws {
    let fixture = Fixtures(), scanner = fixture.scanner
    let reset = Int(now.timeIntervalSince1970) + 600
    let valid = quota("41.5", at: "2026-01-01T11:40:00Z", reset: reset)
    let future = quota("78", at: "2026-01-01T12:05:00Z", reset: reset + 300)
    let foreign = quota("96", at: "2026-01-01T11:58:00Z", reset: reset, limitID: #""fixture-other""#)
    let malformedID = quota("98", at: "2026-01-01T11:59:00Z", reset: reset, limitID: "1")
    let boolean = quota("true", at: "2026-01-01T12:00:00Z", reset: reset)
    try fixture.write(valid + future + foreign + malformedID + boolean, to: fixture.codex)
    let initial = await scanner.scan(at: now, calendar: utc)
    #expect(initial.quotas.map(\.used) == [41.5])
    #expect(!initial.incomplete)
    let later = await scanner.scan(at: now.addingTimeInterval(300), calendar: utc)
    #expect(later.quotas.map(\.used) == [78])
    let expired = await scanner.scan(at: now.addingTimeInterval(900), calendar: utc)
    #expect(expired.quotas.isEmpty)
    let back = await scanner.scan(at: now, calendar: utc)
    #expect(back == initial)
}

@Test func invalidClaudeUsageDoesNotHideAValidMirroredMessage() async throws {
    let fixture = Fixtures()
    let invalid = #"{"type":"assistant","timestamp":"2026-01-01T10:00:00Z","message":{"id":"fixture-message","usage":{"input_tokens":2}}}"#
    let valid = #"{"type":"assistant","timestamp":"2026-01-01T10:00:00Z","message":{"id":"fixture-message","usage":{"input_tokens":2,"output_tokens":4}}}"#
    try fixture.write([invalid, valid, valid, ""].joined(separator: "\n"), to: fixture.claude)
    let summary = await fixture.scanner.scan(at: now, calendar: utc)
    #expect(summary.today.claude.total == 6)
    #expect(summary.incomplete)
}

@Test func bucketOverflowStillProducesAReadableSummary() async throws {
    let fixture = Fixtures()
    let rows = (1...1_002).map { tokenCount($0, input: "1000000000000") }.joined()
    try fixture.write(rows, to: fixture.codex)
    let summary = await fixture.scanner.scan(at: now, calendar: utc)
    #expect(summary.incomplete)
    #expect(summary.today.codex.input == 1_000_000_000_000_000)
    #expect(summary.today.codex.cached == 3_006)
    #expect(summary.today.codex.output == 2_004)

    let output = fixture.root.appendingPathComponent("summary.json")
    try SummaryFile.write(summary, to: output)
    #expect(SummaryFile.read(from: output) == summary)
}
