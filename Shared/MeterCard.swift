import SwiftUI

enum MeterSize {
    case small, medium, large
}

struct MeterCard: View {
    let summary: Summary?
    let now: Date
    let size: MeterSize
    let monochrome: Bool

    @Environment(\.colorScheme) private var scheme

    private var ink: Ink { Ink(scheme: scheme, mono: monochrome) }

    var body: some View {
        Group {
            if let summary {
                let report = MeterReport(summary, now: now)
                if report.hasUsage || (size != .small && !report.summary.quotas.isEmpty) {
                    switch size {
                    case .small: small(report)
                    case .medium: medium(report)
                    case .large: large(report)
                    }
                } else if summary.incomplete {
                    unavailable("집계 미완료", "사용 기록을 모두 읽지 못했습니다.")
                } else {
                    unavailable("사용 기록 없음", "Codex 또는 Claude 사용 후 확인하세요.")
                }
            } else {
                unavailable("사용량 미수신", "Agent Meter를 열어 주세요.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func unavailable(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(verbatim: title).font(.headline)
            Text(verbatim: message).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func small(_ report: MeterReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(report)
            Spacer(minLength: 6)
            SplitBar(usage: report.summary.today, ink: ink)
            Spacer(minLength: 6)
            VStack(spacing: 6) {
                ForEach(Agent.allCases) { agent in
                    provider(agent, report)
                }
            }
        }
    }

    private func medium(_ report: MeterReport) -> some View {
        VStack(spacing: 9) {
            HStack(spacing: 14) {
                heading(report)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if report.hasUsage {
                    VStack(spacing: 4) {
                        weekTotal(report)
                        WeekChart(days: report.summary.days, ink: ink, labels: false)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Divider()
            // Use shared columns when both providers have both windows. Incomplete
            // rows keep their own labels so a weekly value never implies a 5h one.
            ViewThatFits(in: .horizontal) {
                if Agent.allCases.allSatisfy({ report.summary.windows($0, at: now).count == 2 }) {
                    mediumRows(report, paired: true)
                }
                mediumRows(report, paired: false)
            }
        }
    }

    private func mediumRows(_ report: MeterReport, paired: Bool) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 5, verticalSpacing: 9) {
            ForEach(Agent.allCases) { agent in
                let windows = report.summary.windows(agent, at: now)
                GridRow {
                    provider(agent, report).padding(.trailing, 8)
                    if paired {
                        ForEach(windows, id: \.minutes) { window in
                            Text(verbatim: window.label).foregroundStyle(.primary.opacity(0.78))
                                .padding(.leading, window.minutes == 300 ? 0 : 4)
                                .accessibilityLabel("\(window.label) 계정 한도")
                            Text("\(window.percent)%").fontWeight(.medium)
                        }
                        Text("사용")
                    } else {
                        let limits = windows.map { "\($0.label) \($0.percent)%" }.joined(separator: " · ")
                        Text(verbatim: windows.isEmpty ? report.breakdown(agent) : limits + " 사용")
                            .foregroundStyle(Color.primary.opacity(windows.isEmpty ? 0.78 : 1))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityLabel(windows.isEmpty ? report.breakdown(agent) : "계정 한도 사용률, \(limits)")
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }

    private func large(_ report: MeterReport) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                heading(report)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(verbatim: Amount.clock(report.summary.updated) + " 기준")
                        .font(.callout).monospacedDigit().foregroundStyle(.primary.opacity(0.78))
                    if report.hasUsage { weekTotal(report) }
                }
            }
            if report.hasUsage {
                WeekChart(days: report.summary.days, ink: ink)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                ForEach(Agent.allCases) { agent in
                    let windows = report.summary.windows(agent, at: now)
                    if agent == .claude { Divider() }
                    HStack(spacing: 8) {
                        provider(agent, report)
                        Spacer(minLength: 0)
                        if windows.isEmpty {
                            Text(verbatim: report.breakdown(agent)).font(.callout).foregroundStyle(.primary.opacity(0.78))
                        }
                    }
                    ForEach(windows, id: \.minutes) { window in
                        if report.hasUsage {
                            GridRow {
                                Text(verbatim: window.label)
                                    .accessibilityLabel("\(agent.rawValue) \(window.label) 한도")
                                Text("\(window.percent)% 사용").fontWeight(.medium)
                                    .monospacedDigit().gridColumnAlignment(.trailing)
                                LimitBar(value: window, ink: ink)
                                Text(verbatim: Amount.reset(window.reset, now: now) + " 초기화")
                                    .monospacedDigit().foregroundStyle(.primary.opacity(0.78))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .gridColumnAlignment(.trailing)
                            }
                            .accessibilityElement(children: .combine)
                        } else {
                            LimitDetail(value: window, ink: ink, now: now)
                        }
                    }
                }
            }
            .font(.callout).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder
    private func heading(_ report: MeterReport) -> some View {
        if report.hasUsage {
            let amount = report.summary.today.tokens.total
            TokenHeading(title: report.title, value: amount, size: size == .large ? 34 : 31)
                .lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(report.title), \(amount.formatted()) 토큰")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("계정 한도").font(.headline)
                Text(report.summary.incomplete ? "토큰 집계 미완료" : "토큰 사용량 미수신")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func weekTotal(_ report: MeterReport) -> some View {
        let total = report.summary.week.tokens.total
        let days = report.summary.days.count
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(days)일 합계").foregroundStyle(.secondary)
            if size == .medium { Spacer(minLength: 0) }
            Text(verbatim: Amount.compact(total))
                .fontWeight(.semibold).monospacedDigit()
        }
        .font(size == .medium ? .callout : .body)
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days)일 합계, \(total.formatted()) 토큰")
    }

    private func provider(_ agent: Agent, _ report: MeterReport) -> some View {
        let amount = report.amount(for: agent)
        return HStack(spacing: 6) {
            ProviderLabel(agent: agent, ink: ink)
            if size != .large { Spacer(minLength: 0) }
            if report.hasUsage {
                Text(verbatim: amount.map { Amount.compact($0) + (size == .large ? " 토큰" : "") } ?? "기록 없음")
                    .fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(amount == nil ? .secondary : .primary)
            }
        }
        .font(.body).lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(agent.rawValue), \(amount.map { $0.formatted() + " 토큰" } ?? "사용량 미수신")")
    }
}

private struct MeterReport {
    let summary: Summary
    let title: String

    init(_ source: Summary, now: Date) {
        var summary = source
        if summary.days.count > 7 { summary.days = Array(summary.days.suffix(7)) }
        // Keep only the latest valid observation for each provider and period.
        summary.merge([], at: now)
        self.summary = summary

        let calendar = Calendar.current
        let day = summary.today.date
        let period: String
        if calendar.isDate(day, inSameDayAs: now) {
            period = "오늘"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                  calendar.isDate(day, inSameDayAs: yesterday) {
            period = "어제"
        } else {
            period = "\(calendar.component(.month, from: day))/\(calendar.component(.day, from: day))"
        }
        let stale = !summary.isCurrent(at: now)
        if summary.incomplete {
            title = period + (stale ? " · 지연 · 일부 누락" : " · 일부 누락")
        } else {
            title = period + (stale ? " · 갱신 지연" : " 사용량")
        }
    }

    var hasUsage: Bool {
        !summary.days.isEmpty && (!summary.found.isEmpty || summary.week.tokens.total > 0)
    }

    func breakdown(_ agent: Agent) -> String {
        guard let total = amount(for: agent), total > 0 else { return "" }
        let tokens = summary.today[agent]
        return tokens.cached > 0 ? "캐시 읽기 " + Amount.compact(tokens.cached) : "출력 " + Amount.compact(tokens.output)
    }

    func amount(for agent: Agent) -> Int? {
        guard !summary.days.isEmpty,
              summary.found.contains(agent) || summary.week[agent].total > 0 else { return nil }
        return summary.today[agent].total
    }
}
