import Foundation

/// Values for a single card snapshot, independent of the presentation mode.
struct CardReport {
    let summary: Summary
    let now: Date
    let calendar: Calendar

    init(_ source: Summary, now: Date, calendar: Calendar = .current) {
        var summary = source
        summary.days = Array(summary.days.suffix(7))
        summary.merge([], at: now)
        self.summary = summary
        self.now = now
        self.calendar = calendar
    }

    var hasUsage: Bool {
        !summary.days.isEmpty && (!summary.found.isEmpty || summary.week.tokens.total > 0)
    }

    var heading: String {
        let stale = !summary.isCurrent(at: now, calendar: calendar)
        if stale && summary.incomplete { return "갱신 지연 · 일부 누락" }
        if summary.incomplete { return "최근 7일 · 일부 누락" }
        if stale { return "갱신 지연" }
        return "최근 7일"
    }

    var dayLabel: String {
        let day = summary.today.date
        if calendar.isDate(day, inSameDayAs: now) { return "오늘" }
        if let previous = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: previous) { return "어제" }
        return "\(calendar.component(.month, from: day))/\(calendar.component(.day, from: day))"
    }

    var dateRange: String {
        guard let first = summary.days.first?.date, let last = summary.days.last?.date else { return "" }
        let start = "\(calendar.component(.month, from: first))월 \(calendar.component(.day, from: first))일"
        let end = "\(calendar.component(.day, from: last))일"
        if calendar.isDate(first, equalTo: last, toGranularity: .month) { return start + " – " + end }
        return start + " – \(calendar.component(.month, from: last))월 " + end
    }

    func amount(for agent: Agent) -> Int? {
        guard hasUsage, summary.found.contains(agent) || summary.week[agent].total > 0 else { return nil }
        return summary.week[agent].total
    }

    func quota(for agent: Agent) -> Quota? {
        let windows = summary.windows(agent, at: now)
        return windows.first { $0.minutes == 10_080 } ?? windows.first
    }
}
