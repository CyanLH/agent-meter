import SwiftUI
import WidgetKit

struct Reading: TimelineEntry {
    let date: Date
    let summary: Summary?
}

struct MeterTimeline: TimelineProvider {
    func placeholder(in context: Context) -> Reading {
        let now = Date()
        return Reading(date: now, summary: .example(at: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (Reading) -> Void) {
        let now = Date()
        completion(Reading(date: now, summary: context.isPreview ? .example(at: now) : SummaryFile.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Reading>) -> Void) {
        let now = Date()
        let data = SummaryFile.read()
        let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end
        let stale = data?.updated.addingTimeInterval(901)
        let next = now.addingTimeInterval(15 * 60)
        var times: Set<Date> = [now]
        let transitions = [midnight, stale].compactMap { $0 } + (data?.quotas.map(\.reset) ?? [])
        for time in transitions where time > now && time <= now.addingTimeInterval(24 * 3600) {
            times.insert(time)
        }
        let entries = times.sorted().map { Reading(date: $0, summary: data) }
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

struct WidgetContent: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    let reading: Reading
    var size: MeterSize {
        switch family {
        case .systemSmall: .small
        case .systemLarge: .large
        default: .medium
        }
    }

    var body: some View {
        // macOS owns the desktop transition. The host can remove the background
        // independently of the rendering mode, including on a cached timeline.
        let appearance: CardAppearance = mode == .fullColor && showsBackground ? .color : .system
        MeterCard(summary: reading.summary, now: reading.date, size: size, appearance: appearance)
            .containerBackground(for: .widget) {
                CardSky(opaque: true)
            }
            .widgetURL(URL(string: "agentmeter://usage"))
    }
}

@main
struct AgentMeterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SummaryFile.kind, provider: MeterTimeline()) { entry in
            WidgetContent(reading: entry)
        }
        .configurationDisplayName("에이전트 사용량")
        .containerBackgroundRemovable(true)
        .description("Codex와 Claude Code의 토큰 사용량과 최근 7일 추이를 확인합니다.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#Preview("소형", as: .systemSmall) {
    AgentMeterWidget()
} timeline: {
    Reading(date: .now, summary: .example(at: .now))
}

#Preview("중형", as: .systemMedium) {
    AgentMeterWidget()
} timeline: {
    Reading(date: .now, summary: .example(at: .now))
}

#Preview("대형", as: .systemLarge) {
    AgentMeterWidget()
} timeline: {
    Reading(date: .now, summary: .example(at: .now))
}
