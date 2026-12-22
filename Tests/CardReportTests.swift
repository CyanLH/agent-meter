import Foundation
import Testing
@testable import MeterCore

@Suite struct CardReportTests {
    let now = Date(timeIntervalSince1970: 1_767_268_800)

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func report(_ summary: Summary, after seconds: Double = 0) -> CardReport {
        CardReport(summary, now: now.addingTimeInterval(seconds), calendar: calendar)
    }

    @Test func weekUsesSevenDaysAndMissingProviderIsNotZero() {
        var summary = Summary.empty(at: now, calendar: calendar)
        summary.found = [.codex]
        #expect(report(summary).amount(for: .codex) == 0)
        #expect(report(summary).amount(for: .claude) == nil)
        summary.days[0].codex = Tokens(input: 7)
        summary.days[6].codex = Tokens(input: 5)
        summary.days[3].claude = Tokens(input: 31)
        summary.days.insert(DayUsage(date: now.addingTimeInterval(-7 * 86_400), codex: Tokens(input: 300)), at: 0)
        let card = report(summary)
        #expect(card.amount(for: .codex) == 12)
        #expect(card.amount(for: .claude) == 31)
        #expect(card.summary.week.tokens.total == 43)
        #expect(card.summary.today.tokens.total == 5)
    }

    @Test func aMissingOrExpiredWeekNeverRelabelsFiveHours() {
        var summary = Summary.empty(at: now, calendar: calendar)
        summary.quotas = [
            Quota(agent: .claude, minutes: 300, used: 44, reset: now.addingTimeInterval(9000), observed: now),
            Quota(agent: .claude, minutes: 10_080, used: 22, reset: now.addingTimeInterval(120), observed: now)
        ]
        #expect(!report(summary).hasUsage)
        #expect(report(summary).quota(for: .claude)?.label == "주간")
        #expect(report(summary).quota(for: .claude)?.percent == 22)
        #expect(report(summary).quota(for: .codex) == nil)
        #expect(report(summary, after: 120).quota(for: .claude)?.label == "5시간")
        #expect(report(summary, after: 120).quota(for: .claude)?.percent == 44)
        #expect(report(summary, after: 9000).quota(for: .claude) == nil)
    }

    @Test func staleDataKeepsItsOriginalDateRange() throws {
        let first = try #require(Date.sampleTime("2026-01-03T12:00:00Z"))
        var summary = Summary.empty(at: first, calendar: calendar)
        summary.incomplete = true
        let previous = CardReport(summary, now: first.addingTimeInterval(86_400), calendar: calendar)
        #expect(previous.dayLabel == "어제")
        #expect(previous.dateRange == "12월 28일 – 1월 3일")
        #expect(previous.heading.contains("누락"))
        #expect(previous.heading.contains("지연"))
    }

    @Test func trendHandlesEmptyZeroAndConstantValues() {
        #expect(TrendSeries([]).levels.isEmpty)
        #expect(TrendSeries([0, 0, 0]).levels == [0, 0, 0])
        #expect(TrendSeries([4, 4, 4]).levels == [0.5, 0.5, 0.5])
        #expect(TrendSeries([4]).slope(at: 0) == 0)
    }

    @Test func curveStaysWithinDailyExtremes() {
        let trend = TrendSeries([0, 123, 124, 4, 4, 3_000_000_000, 1])
        for i in trend.levels.indices.dropFirst() {
            let a = trend.levels[i - 1], b = trend.levels[i]
            let range = min(a, b)...max(a, b)
            #expect((0...1).contains(b))
            #expect(range.contains(a + trend.slope(at: i - 1) / 3))
            #expect(range.contains(b - trend.slope(at: i) / 3))
        }
        #expect(trend.slope(at: 2) == 0)
        #expect(trend.slope(at: 5) == 0)
    }
}
