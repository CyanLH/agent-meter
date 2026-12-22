import Foundation
import Testing
@testable import MeterCore

@Test func sameScannerRollsTodayAndSevenDayWindowAtLocalMidnight() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
    let beforeMidnight = try #require(Date.sampleTime("2026-01-07T23:59:59+09:00"))
    let afterMidnight = try #require(Date.sampleTime("2026-01-08T00:00:01+09:00"))
    let expiredDay = try #require(Date.sampleTime("2026-01-01T00:00:00+09:00"))
    let oldestRemainingDay = try #require(Date.sampleTime("2026-01-02T00:00:00+09:00"))
    let january6 = try #require(Date.sampleTime("2026-01-06T00:00:00+09:00"))
    let january7 = try #require(Date.sampleTime("2026-01-07T00:00:00+09:00"))
    let january8 = try #require(Date.sampleTime("2026-01-08T00:00:00+09:00"))

    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: home) }
    let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
    try manager.createDirectory(at: sessions, withIntermediateDirectories: true)
    let log = sessions.appendingPathComponent("rollover.jsonl")

    let records = [
        rolloverTokenCount("2026-01-01T00:00:00+09:00", input: 13, cumulative: 13),
        rolloverTokenCount("2026-01-02T00:00:00+09:00", input: 5, cumulative: 18),
        rolloverTokenCount("2026-01-06T12:00:00+09:00", input: 7, cumulative: 25),
        rolloverTokenCount("2026-01-07T23:59:58+09:00", input: 11, cumulative: 36),
        rolloverTokenCount("2026-01-08T00:00:00+09:00", input: 17, cumulative: 53),
    ].joined(separator: "\n") + "\n"
    try records.write(to: log, atomically: true, encoding: .utf8)
    try manager.setAttributes([.modificationDate: beforeMidnight], ofItemAtPath: log.path)

    let scanner = UsageScanner(home: home)
    let before = await scanner.scan(at: beforeMidnight, calendar: calendar)
    // Keep the same fixture and scanner so advancing the clock drives the rollover.
    let after = await scanner.scan(at: afterMidnight, calendar: calendar)

    #expect(before.days.count == 7)
    #expect(before.days.first?.date == expiredDay)
    #expect(before.days.first?.tokens.total == 13)
    #expect(before.today.date == january7)
    #expect(before.today.tokens.total == 11)
    let beforeYesterday = try #require(before.days.dropLast().last)
    #expect(beforeYesterday.date == january6)
    #expect(beforeYesterday.tokens.total == 7)
    #expect(before.week.tokens.total == 36)

    #expect(after.days.count == 7)
    #expect(after.days.first?.date == oldestRemainingDay)
    #expect(after.days.first?.tokens.total == 5)
    #expect(!after.days.contains { $0.date == expiredDay })
    #expect(after.today.date == january8)
    #expect(after.today.tokens.total == 17)
    let afterYesterday = try #require(after.days.dropLast().last)
    #expect(afterYesterday.date == january7)
    #expect(afterYesterday.tokens.total == 11)
    #expect(after.week.tokens.total == 40)
}

private func rolloverTokenCount(_ timestamp: String, input: Int, cumulative: Int) -> String {
    #"{"type":"event_msg","timestamp":"\#(timestamp)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(cumulative)},"last_token_usage":{"input_tokens":\#(input),"output_tokens":0}}}}"#
}
