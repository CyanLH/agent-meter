import SwiftUI

struct Details: View {
    @Bindable var model: UsageModel
    @Environment(\.colorScheme) private var scheme
    @State private var day: Date?
    @State private var week = false
    @State private var settings = false
    @State private var info = false

    private var ink: Ink { Ink(scheme: scheme) }
    private var selected: DayUsage? { model.summary?.days.first { $0.date == day } }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Text("Agent Meter").font(.headline)
                Spacer()
                if let data = model.summary {
                    Text(Amount.clock(data.updated) + " 갱신")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    model.reload(manual: true)
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                        .symbolEffect(.rotate, options: .repeating, isActive: model.busy)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)
                .help("지금 새로고침").accessibilityLabel("지금 새로고침")
                .keyboardShortcut("r")
                .disabled(model.busy)
            }
            if let data = model.summary {
                let display = week ? data.week : selected ?? data.today
                let today = display.date == data.today.date
                let date = display.date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day())
                HStack(alignment: .center) {
                    TokenHeading(title: week ? "최근 7일 합계" : (today ? "오늘 사용량" : date + " 사용량"),
                                 value: display.tokens.total, size: 36)
                        .help(display.tokens.total.formatted() + " 토큰")
                    Spacer(minLength: 4)
                    Picker("기간", selection: Binding(get: { week ? 1 : (selected == nil ? 0 : 2) }, set: {
                        if $0 != 2 { day = nil }
                        week = $0 == 1
                    })) {
                        Text("오늘").tag(0)
                        Text("7일").tag(1)
                        if selected != nil { Text("일별").tag(2) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: selected == nil ? 106 : 145)
                }
                WeekChart(days: data.days, ink: ink, selected: week ? .distantPast : display.date) { value in
                    week = false
                    day = value == data.today.date ? nil : value
                }
                .frame(height: 82)
                VStack(spacing: 10) {
                    ForEach(Agent.allCases) { agent in
                        HStack {
                            ProviderLabel(agent: agent, ink: ink)
                            Spacer()
                            if data.found.contains(agent) {
                                Text(display[agent].total.formatted()).monospacedDigit().fontWeight(.medium)
                            } else {
                                Text("기록 없음").foregroundStyle(.secondary)
                            }
                        }.accessibilityElement(children: .combine)
                    }
                }
                HStack(spacing: 0) {
                    bucket("입력", display.tokens.input)
                    Spacer()
                    bucket("캐시 읽기", display.tokens.cached)
                    Spacer()
                    bucket("출력", display.tokens.output)
                }
                .padding(.vertical, 9).padding(.horizontal, 13)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
                if data.found.isEmpty {
                    notice("Codex 또는 Claude Code에서 대화를 시작하면 이곳에 기록이 표시됩니다.")
                }
                if data.incomplete { notice("일부 기록을 읽지 못해 합계가 적게 표시될 수 있어요.") }
                if model.writeFailed { notice("위젯용 집계 파일을 저장하지 못했어요.") }
                ForEach(Agent.allCases) { agent in
                    let quotas = data.windows(agent, at: data.updated)
                    if let latest = quotas.map(\.observed).max() {
                        VStack(spacing: 10) {
                            HStack {
                                Text(agent.rawValue + " 계정 한도").font(.headline)
                                Spacer()
                                Text(verbatim: Amount.reset(latest, now: data.updated) + " 기준")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(quotas, id: \.minutes) { quota in
                                LimitDetail(value: quota, ink: ink, now: data.updated)
                            }
                        }
                    }
                }
            } else {
                ProgressView("사용량을 집계하고 있어요").frame(maxWidth: .infinity, minHeight: 156)
            }
            Divider()
            HStack {
                Label("데스크톱", systemImage: "macwindow")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("데스크톱 위젯", selection: $model.mode) {
                    ForEach(PanelMode.allCases) { mode in Text(mode.name).tag(mode) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 202)
            }
            if settings {
                Toggle("메뉴 막대에 오늘 사용량 표시", isOn: $model.showValue)
                    .toggleStyle(.switch).controlSize(.small)
            }
            if info {
                Text("이 Mac에 기록된 토큰을 집계합니다. 입력은 캐시 쓰기를 포함하고 캐시 읽기는 따로 셉니다. 계정 한도는 Codex 기록에 있을 때만 표시합니다.\n\n데스크톱 카드는 드래그로 옮기고 두 번 클릭해 열 수 있습니다. 시스템 위젯은 위젯 편집에서 Agent Meter를 추가하세요.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Button { settings.toggle() } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("메뉴 막대 설정").help("메뉴 막대 설정")
                Button { info.toggle() } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("집계 방식과 사용법").help("집계 방식과 사용법")
                Spacer()
                Button("종료") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: 364)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.summary?.today.date) { day = nil }
    }

    private func bucket(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Amount.compact(value)).font(.system(.body, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " " + value.formatted() + " 토큰")
        .help(value.formatted() + " 토큰")
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "info.circle").font(.callout)
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
