import SwiftUI
import WidgetKit

enum Amount {
    static func compact(_ count: Int) -> String {
        for (scale, suffix) in [(1_000_000_000_000, "T"), (1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")] {
            if count >= scale {
                let value = Double(count) / Double(scale)
                if value >= 999.5, scale < 1_000_000_000_000 { return compact(scale * 1_000) }
                let digits = value < 10 ? 2 : (value < 100 ? 1 : 0)
                return value.formatted(.number.precision(.fractionLength(0...digits))) + suffix
            }
        }
        return count.formatted()
    }

    static func clock(_ time: Date) -> String {
        let calendar = Calendar.current
        return String(format: "%02d:%02d", calendar.component(.hour, from: time), calendar.component(.minute, from: time))
    }

    static func reset(_ reset: Date, now: Date) -> String {
        if Calendar.current.isDate(reset, inSameDayAs: now) { return "오늘 " + clock(reset) }
        return reset.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day()) + " " + clock(reset)
    }
}

struct Ink {
    let scheme: ColorScheme
    var mono = false

    func color(_ agent: Agent) -> Color {
        if mono { return .primary.opacity(agent == .codex ? 1 : 0.58) }
        switch (agent, scheme) {
        case (.codex, .dark): return Color(red: 0.28, green: 0.76, blue: 1)
        case (.claude, .dark): return Color(red: 1, green: 0.66, blue: 0.37)
        case (.codex, _): return Color(red: 0, green: 0.43, blue: 0.93)
        case (.claude, _): return Color(red: 0.91, green: 0.38, blue: 0.09)
        }
    }
}

struct ProviderLabel: View {
    let agent: Agent
    let ink: Ink
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(ink.color(agent)).frame(width: 8, height: 8).widgetAccentable()
            Text(verbatim: agent.rawValue).fontWeight(.medium)
        }
    }
}

struct TokenHeading: View {
    let title: String
    let value: Int
    var size: CGFloat = 34
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.78))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: Amount.compact(value))
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit().tracking(-0.7)
                Text("토큰").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(value.formatted()) 토큰")
        }
    }
}

struct SplitBar: View {
    let usage: DayUsage
    let ink: Ink
    var body: some View {
        GeometryReader { box in
            let both = usage.codex.total > 0 && usage.claude.total > 0
            let gap: CGFloat = both ? 2 : 0
            let fraction = CGFloat(usage.codex.total) / CGFloat(max(usage.tokens.total, 1))
            if usage.tokens.total == 0 {
                Capsule().fill(.quaternary)
            } else {
                HStack(spacing: gap) {
                    Capsule().fill(ink.color(.codex))
                        .frame(width: (box.size.width - gap) * fraction)
                    Capsule().fill(ink.color(.claude))
                }
            }
        }
        .frame(height: 6).widgetAccentable().accessibilityHidden(true)
    }
}

/// Seven stacked columns share one baseline and scale across both providers.
struct WeekChart: View {
    let days: [DayUsage]
    let ink: Ink
    var labels = true
    var selected: Date?
    var choose: ((Date) -> Void)?

    var body: some View {
        let peak = max(days.map { $0.tokens.total }.max() ?? 0, 1)
        HStack(spacing: labels ? 7 : 6) {
            ForEach(days) { day in
                let highlight = day.date == (selected ?? days.last?.date)
                let bar = VStack(spacing: 6) {
                    GeometryReader { box in
                        let unit = box.size.height / CGFloat(peak)
                        let totalHeight = max(3, CGFloat(day.tokens.total) * unit)
                        ZStack(alignment: .bottom) {
                            if labels {
                                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.045))
                            }
                            VStack(spacing: 0) {
                                Rectangle().fill(ink.color(.claude))
                                    .frame(height: totalHeight * CGFloat(day.claude.total) / CGFloat(max(1, day.tokens.total)))
                                Rectangle().fill(day.tokens.total == 0 ? Color.secondary.opacity(0.36) : ink.color(.codex))
                            }
                            .frame(height: totalHeight)
                            .clipShape(RoundedRectangle(cornerRadius: labels ? 5 : 2.7, style: .continuous))
                            .opacity(highlight ? 1 : (labels ? 0.68 : 0.55))
                            .widgetAccentable()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    if labels {
                        Text(day.date, format: .dateTime.locale(Locale(identifier: "ko_KR")).weekday(.abbreviated))
                            .font(.system(size: 11, weight: highlight ? .bold : .regular))
                            .foregroundStyle(highlight ? .primary : .secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.date.formatted(date: .abbreviated, time: .omitted)), \(day.tokens.total.formatted()) 토큰")
                if let choose {
                    Button { choose(day.date) } label: { bar }
                        .buttonStyle(.plain)
                        .help(day.tokens.total.formatted() + " 토큰")
                } else {
                    bar
                }
            }
        }
    }
}

struct LimitBar: View {
    let value: Quota
    let ink: Ink

    var body: some View {
        GeometryReader { frame in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(ink.color(value.agent))
                        .frame(width: frame.size.width * CGFloat(value.used / 100)).widgetAccentable()
                }
        }
        .frame(height: 5).accessibilityHidden(true)
    }
}

struct LimitDetail: View {
    let value: Quota
    let ink: Ink
    let now: Date
    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: value.label).fontWeight(.medium)
                Text("\(value.percent)% 사용").fontWeight(.semibold).monospacedDigit()
                Spacer(minLength: 3)
                Text(verbatim: Amount.reset(value.reset, now: now) + " 초기화")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
            LimitBar(value: value, ink: ink)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Summary {
    // Gallery previews and debug snapshots only. The installed widget never substitutes these for missing data.
    static func example(at now: Date) -> Summary {
        var sample = Summary.empty(at: now)
        let values = [(460,210), (870,240), (540,380), (1020,570), (780,140), (330,340), (890,350)]
        for (index, pair) in values.enumerated() {
            sample.days[index].codex = Tokens(input: pair.0 * 240, cached: pair.0 * 680, output: pair.0 * 80)
            sample.days[index].claude = Tokens(input: pair.1 * 400, cached: pair.1 * 500, output: pair.1 * 100)
        }
        sample.found = Agent.allCases
        sample.quotas = [
            Quota(agent: .codex, minutes: 300, used: 36, reset: now.addingTimeInterval(8400), observed: now),
            Quota(agent: .codex, minutes: 10080, used: 62, reset: now.addingTimeInterval(183600), observed: now),
            Quota(agent: .claude, minutes: 300, used: 54, reset: now.addingTimeInterval(5400), observed: now),
            Quota(agent: .claude, minutes: 10080, used: 28, reset: now.addingTimeInterval(356400), observed: now)
        ]
        return sample
    }
}
