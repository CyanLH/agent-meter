import SwiftUI

/// Both appearances use exactly the same geometry, including the endpoint.
struct TrendChart: View {
    let days: [DayUsage]
    let ink: Color
    var agent: Agent?
    var labels = false

    var body: some View {
        let series = TrendSeries(days.map { day in
            agent.map { day[$0].total } ?? day.tokens.total
        })
        let mini = agent != nil
        GeometryReader { box in
            let inset: CGFloat = mini ? 1 : 6
            let width = max(0, box.size.width - 2 * inset)
            let height = max(1, box.size.height - (labels ? 22 : 0))
            let step = width / CGFloat(max(days.count - 1, 1))
            let vertical = max(1, height - (mini ? 2 : 12))
            let bottom = height - (mini ? 1 : 4)
            let points = series.levels.enumerated().map {
                CGPoint(x: inset + CGFloat($0.offset) * step, y: bottom - $0.element * vertical)
            }
            ZStack(alignment: .topLeading) {
                if !mini {
                    Path { path in
                        for point in points {
                            path.move(to: CGPoint(x: point.x, y: 1))
                            path.addLine(to: CGPoint(x: point.x, y: height))
                        }
                    }
                    .stroke(.primary.opacity(0.24), style: StrokeStyle(lineWidth: 0.6, dash: [1.2, 2.25]))
                }
                if let first = points.first, let last = points.last {
                    let line = curve(series, points: points, dx: step, dy: vertical)
                    Path { fill in
                        fill.addPath(line)
                        fill.addLine(to: CGPoint(x: last.x, y: height))
                        fill.addLine(to: CGPoint(x: first.x, y: height))
                        fill.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [ink.opacity(mini ? 0.26 : 0.46), ink.opacity(0.01)],
                                         startPoint: .top, endPoint: .bottom))
                    line.stroke(ink, style: StrokeStyle(lineWidth: mini ? 1.5 : 2.35, lineCap: .round, lineJoin: .round))
                    if !mini {
                        Circle().fill(ink.opacity(0.25)).frame(width: 12, height: 12).position(last)
                        Circle().fill(ink).frame(width: 6.5, height: 6.5).position(last)
                    }
                }
                if labels {
                    ForEach(days.indices, id: \.self) { index in
                        let latest = index == days.count - 1
                        Text(days[index].date, format: .dateTime.locale(Locale(identifier: "ko_KR")).weekday(.abbreviated))
                            .font(.system(size: 11, weight: latest ? .bold : .medium))
                            .opacity(latest ? 1 : 0.75)
                            .position(x: points[index].x, y: height + 13)
                    }
                }
            }
        }
        .accessibilityHidden(!labels)
    }

    private func curve(_ series: TrendSeries, points: [CGPoint], dx: CGFloat, dy: CGFloat) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for i in points.indices.dropFirst() {
                let a = points[i - 1], b = points[i]
                path.addCurve(to: b,
                              control1: CGPoint(x: a.x + dx / 3, y: a.y - series.slope(at: i - 1) * dy / 3),
                              control2: CGPoint(x: b.x - dx / 3, y: b.y + series.slope(at: i) * dy / 3))
            }
        }
    }
}
