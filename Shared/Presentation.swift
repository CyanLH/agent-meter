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

struct AgentMark: View {
    let agent: Agent
    let tint: Color
    let side: CGFloat

    var body: some View {
        Image(agent == .codex ? "CodexMark" : "ClaudeMark")
            .renderingMode(.template).resizable().scaledToFit()
            .foregroundStyle(tint).frame(width: side, height: side)
            .widgetAccentable().accessibilityHidden(true)
    }
}

extension AgentMark {
    init(agent: Agent, appearance: CardAppearance, side: CGFloat) {
        self.init(agent: agent, tint: appearance.tint(agent), side: side)
    }
}

struct TokenAmount: View {
    let value: Int
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: Amount.compact(value))
                .font(.system(size: size, weight: .medium)).tracking(-size * 0.038)
            Text("토큰").font(.system(size: 13, weight: .medium)).opacity(0.75)
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value.formatted()) 토큰")
    }
}

struct LimitDetail: View {
    let value: Quota
    let tint: Color
    let now: Date

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Text(verbatim: value.label).frame(width: 34, alignment: .leading)
            Text("\(value.percent)% 사용").fontWeight(.semibold).monospacedDigit()
                .frame(width: 65, alignment: .leading)
            GeometryReader { frame in
                Capsule().fill(.primary.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint).frame(width: frame.size.width * CGFloat(value.used / 100))
                    }
            }
            .frame(height: 5).accessibilityHidden(true)
            Text(verbatim: Amount.reset(value.reset, now: now) + " 초기화")
                .opacity(0.84).frame(width: 122, alignment: .trailing)
        }
        .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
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
