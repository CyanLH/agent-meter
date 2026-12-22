import SwiftUI
import WidgetKit

enum MeterSize {
    case small, medium, large
}

struct MeterCard: View {
    let summary: Summary?
    let now: Date
    let size: MeterSize
    let appearance: CardAppearance

    var body: some View {
        Group {
            if let summary {
                let report = CardReport(summary, now: now)
                if report.hasUsage {
                    switch size {
                    case .small: small(report)
                    case .medium: medium(report)
                    case .large: large(report)
                    }
                } else if !report.summary.quotas.isEmpty {
                    limitsOnly(report)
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
        .foregroundStyle(appearance.text)
        .lineLimit(1).minimumScaleFactor(0.72)
    }

    private func small(_ report: CardReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(report)
            number(report)
            Spacer(minLength: 3)
            TrendChart(days: report.summary.days, ink: appearance.line)
                .frame(maxHeight: 48)
            Spacer(minLength: 4)
            daily(report)
        }
    }

    private func medium(_ report: CardReport) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    heading(report)
                    number(report)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                TrendChart(days: report.summary.days, ink: appearance.line)
                    .frame(maxWidth: .infinity, maxHeight: 54)
            }
            Spacer(minLength: 7)
            VStack(spacing: 10) {
                ForEach(Agent.allCases) { agent in
                    HStack(spacing: 6) {
                        logo(agent, side: 17)
                        Text(agent.rawValue).fontWeight(.medium)
                        Spacer(minLength: 2)
                        Text(verbatim: detail(report, agent)).font(.system(size: 12)).opacity(0.83)
                        amount(report, agent).frame(width: 58, alignment: .trailing)
                    }
                    .font(.system(size: 13))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func large(_ report: CardReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                heading(report)
                Spacer(minLength: 4)
                Text(verbatim: report.dateRange).font(.system(size: 12, weight: .medium)).opacity(0.8)
            }
            HStack(alignment: .firstTextBaseline) {
                number(report)
                Spacer(minLength: 6)
                daily(report)
            }
            Spacer(minLength: 7)
            TrendChart(days: report.summary.days, ink: appearance.line, labels: true)
                .frame(maxHeight: 109)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(report.summary.days.map {
                    $0.date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day())
                        + " " + $0.tokens.total.formatted() + " 토큰"
                }.joined(separator: ", "))
            Spacer(minLength: 10)
            row(report, .codex)
            Spacer(minLength: 6)
            Rectangle().fill(appearance.text.opacity(0.21)).frame(height: 0.6).padding(.leading, 36)
            Spacer(minLength: 6)
            row(report, .claude)
        }
    }

    private func heading(_ report: CardReport) -> some View {
        Text(verbatim: report.heading).font(.system(size: size == .large ? 15 : 13, weight: .semibold))
    }

    private func number(_ report: CardReport) -> some View {
        let value = report.summary.week.tokens.total
        let font: CGFloat = size == .large ? 38 : (size == .medium ? 31 : 29)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: Amount.compact(value))
                .font(.system(size: font, weight: .medium)).tracking(-font * 0.038)
            Text("토큰").font(.system(size: 13, weight: .medium)).opacity(0.75)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("최근 7일 합계, \(value.formatted()) 토큰")
    }

    private func daily(_ report: CardReport) -> some View {
        let total = report.summary.today.tokens.total
        return Text(verbatim: report.dayLabel + " " + Amount.compact(total))
            .font(.system(size: size == .small ? 12 : 14, weight: .medium)).opacity(0.93)
            .accessibilityLabel("\(report.dayLabel) 사용량, \(total.formatted()) 토큰")
    }

    private func row(_ report: CardReport, _ agent: Agent) -> some View {
        HStack(spacing: 10) {
            logo(agent, side: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(agent.rawValue).font(.system(size: 15, weight: .semibold))
                Text(verbatim: detail(report, agent)).font(.system(size: 12)).opacity(0.82)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            if report.amount(for: agent) != nil {
                TrendChart(days: report.summary.days, ink: appearance.tint(agent), agent: agent)
                    .frame(maxWidth: 71, maxHeight: 27)
            }
            amount(report, agent).font(.system(size: 18)).tracking(-0.3).frame(width: 68, alignment: .trailing)
        }
        .frame(height: 43)
        .accessibilityElement(children: .combine)
    }

    private func logo(_ agent: Agent, side: CGFloat) -> some View {
        Image(agent == .codex ? "CodexMark" : "ClaudeMark")
            .renderingMode(.template).resizable().scaledToFit()
            .foregroundStyle(appearance.tint(agent)).frame(width: side, height: side)
            .widgetAccentable().accessibilityHidden(true)
    }

    private func detail(_ report: CardReport, _ agent: Agent) -> String {
        if let quota = report.quota(for: agent) { return "\(quota.label) 한도 \(quota.percent)%" }
        guard report.amount(for: agent) != nil else { return "기록 없음" }
        return report.dayLabel + " " + Amount.compact(report.summary.today[agent].total)
    }

    private func amount(_ report: CardReport, _ agent: Agent) -> some View {
        let value = report.amount(for: agent)
        return Text(verbatim: value.map(Amount.compact) ?? "—")
            .fontWeight(size == .large ? .medium : .semibold)
            .accessibilityLabel(value.map { "최근 7일 \($0.formatted()) 토큰" } ?? "사용량 미수신")
    }

    private func limitsOnly(_ report: CardReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("계정 한도").font(.headline)
            ForEach(Agent.allCases) { agent in
                if let quota = report.quota(for: agent) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(agent.rawValue).fontWeight(.medium)
                            Spacer(minLength: 3)
                            Text("\(quota.label) \(quota.percent)%")
                        }
                        if size != .small {
                            Text(verbatim: Amount.reset(quota.reset, now: now) + " 초기화").opacity(0.8)
                        }
                    }.font(.system(size: 12)).accessibilityElement(children: .combine)
                }
            }
            Text(report.summary.incomplete ? "토큰 집계 미완료" : "토큰 사용량 미수신")
                .font(.caption).opacity(0.8)
        }
    }

    private func unavailable(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "chart.bar.xaxis").font(.title2).opacity(0.8).accessibilityHidden(true)
            Text(verbatim: title).font(.headline)
            Text(verbatim: message).font(.callout).opacity(0.8).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
