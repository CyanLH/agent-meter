import SwiftUI

struct Details: View {
    @Bindable var model: UsageModel
    var measuring = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var day: Date?
    @State private var week = true
    @State private var page = Page.usage

    private enum Page: String {
        case usage = "Agent Meter"
        case settings = "설정"
        case info = "집계 방식과 사용법"
    }

    private var secondary: Color { .primary.opacity(contrast == .increased ? 1 : 0.84) }
    private var line: Color {
        scheme == .dark ? CardAppearance.color.line : Color(red: 0.02, green: 0.31, blue: 0.68)
    }

    private func tint(for agent: Agent) -> Color {
        if scheme == .dark { return CardAppearance.color.tint(agent) }
        switch agent {
        case .codex: return Color(red: 0, green: 0.34, blue: 0.60)
        case .claude: return Color(red: 0.64, green: 0.24, blue: 0.04)
        }
    }

    private var selected: DayUsage? { model.summary?.days.first { $0.date == day } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(page.rawValue).font(.headline)
                Spacer()
                if page == .usage {
                    if let data = model.summary {
                        Text(Amount.clock(data.updated) + " 갱신")
                            .font(.caption).foregroundStyle(secondary)
                    }
                    Button {
                        model.reload(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                            .symbolEffect(.rotate, options: .repeating, isActive: model.busy)
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                    .help("지금 새로고침").accessibilityLabel("지금 새로고침")
                    .keyboardShortcut("r")
                    .disabled(model.busy)
                } else {
                    Button("완료") { page = .usage }
                        .buttonStyle(.glass)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .frame(height: 28)
            // Measure the usage page once when opening. Subsequent navigation and
            // quota updates stay inside the same window, with the controls pinned.
            if measuring {
                content.fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    content
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(page)
            }
            Divider()
            HStack {
                Label("데스크톱", systemImage: "macwindow")
                    .foregroundStyle(secondary)
                Spacer(minLength: 4)
                Picker("데스크톱 위젯", selection: $model.mode) {
                    ForEach(PanelMode.allCases) { mode in Text(mode.name).tag(mode) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 202)
            }
            HStack(spacing: 14) {
                Button { page = page == .settings ? .usage : .settings } label: {
                    Image(systemName: "gearshape").frame(width: 20, height: 20)
                }
                .foregroundStyle(page == .settings ? line : secondary)
                .accessibilityLabel("설정").help("설정").keyboardShortcut(",")
                Button { page = page == .info ? .usage : .info } label: {
                    Image(systemName: "info.circle").frame(width: 20, height: 20)
                }
                .foregroundStyle(page == .info ? line : secondary)
                .accessibilityLabel("집계 방식과 사용법").help("집계 방식과 사용법")
                Spacer()
                Button("종료") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain).foregroundStyle(secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .onChange(of: model.summary?.today.date) { day = nil }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if page == .settings {
                preferences
                    .onAppear { model.loginItem.refresh() }
                Divider()
            } else if page == .info {
                Text("이 Mac에 기록된 토큰을 집계합니다. 입력은 캐시 쓰기를 포함하고 캐시 읽기는 따로 셉니다.\n\n계정 한도는 Codex 기록과 Claude Code 상태줄에서 가져옵니다. Claude는 설정에서 연동할 수 있습니다.\n\n데스크톱 카드에 포인터를 올리거나 메뉴를 열면 색이 들어옵니다. 카드는 드래그로 옮기고 두 번 클릭해 열 수 있습니다.\n\n시스템 위젯은 위젯 편집에서 추가하세요. 색상 전환은 시스템 설정 → 데스크탑 및 Dock → 데스크탑에서 위젯 어둡게 하기에서 ‘자동’을 선택하세요.")
                    .font(.callout).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            if let data = model.summary {
                metrics(data)
            } else {
                ProgressView("사용량을 집계하고 있어요").frame(maxWidth: .infinity, minHeight: 156)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    private var preferences: some View {
        let loginItem = model.loginItem
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                )) {
                    Text("로그인 시 자동 실행").frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(loginItem.requiresApproval)
                if let message = loginItem.notice {
                    notice(message)
                } else if loginItem.requiresApproval {
                    notice("시스템 설정에서 Agent Meter의 자동 실행을 허용해 주세요.")
                }
                if loginItem.requiresApproval || loginItem.notice != nil {
                    Button("로그인 항목 열기") { loginItem.openSettings() }
                }
            }
            Divider()
            Toggle(isOn: $model.showValue) {
                Text("메뉴 막대에 오늘 사용량 표시").frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { model.claudeLinked },
                    set: { model.setClaudeLinked($0) }
                )) {
                    Text("Claude 계정 한도 연동").frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Claude Code 사용자 설정의 상태줄 명령을 변경해 5시간·주간 사용률과 초기화 시각을 받습니다. 기존 명령도 계속 실행됩니다.")
                    .font(.callout).foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = model.claudeNotice {
                notice(message)
            } else if model.claudeLinked, let data = model.summary,
                      data.windows(.claude, at: data.updated).isEmpty {
                notice("한도 정보를 기다리고 있어요. Claude Code에서 /usage를 열어 보세요. 값이 없으면 새 세션에서 확인해 주세요.")
            }
        }
        .toggleStyle(.switch).controlSize(.small)
    }

    private func metrics(_ data: Summary) -> some View {
        let report = CardReport(data, now: Date())
        let display = week ? data.week : selected ?? data.today
        let date = display.date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day())
        let title = week ? report.heading : (selected == nil ? report.dayLabel + " 사용량" : date + " 사용량")
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 4)
                    Text(verbatim: report.dateRange).font(.system(size: 12, weight: .medium)).opacity(0.8)
                }
                HStack {
                    TokenAmount(value: display.tokens.total, size: 38)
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
            }
            TrendChart(days: data.days, ink: line, labels: true,
                       selected: week ? nil : display.date) { value in
                week = false
                day = value == data.today.date ? nil : value
            }
            .frame(height: 88)
            ForEach(Agent.allCases) { agent in
                provider(report, agent: agent, display: display)
                Divider()
            }
            HStack(spacing: 0) {
                bucket("입력", display.tokens.input)
                Spacer()
                bucket("캐시 읽기", display.tokens.cached)
                Spacer()
                bucket("출력", display.tokens.output)
            }
            if data.found.isEmpty {
                notice("Codex 또는 Claude Code에서 대화를 시작하면 이곳에 기록이 표시됩니다.")
            }
            if data.incomplete { notice("일부 기록을 읽지 못해 합계가 적게 표시될 수 있어요.") }
            if model.writeFailed { notice("위젯용 집계 파일을 저장하지 못했어요.") }
        }
    }

    private func provider(_ report: CardReport, agent: Agent, display: DayUsage) -> some View {
        let quotas = report.summary.windows(agent, at: report.now)
        let tint = tint(for: agent)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                AgentMark(agent: agent, tint: tint, side: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(agent.rawValue).font(.system(size: 15, weight: .semibold))
                    if let latest = quotas.map(\.observed).max() {
                        Text(verbatim: "최근 수신 " + Amount.reset(latest, now: report.now))
                            .font(.caption).opacity(0.8)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                if report.amount(for: agent) != nil {
                    if week {
                        TrendChart(days: report.summary.days, ink: tint, agent: agent)
                            .frame(maxWidth: 62, minHeight: 26, maxHeight: 26)
                    }
                    Text(display[agent].total.formatted())
                        .font(.system(size: 16, weight: .medium)).monospacedDigit()
                        .accessibilityLabel(display[agent].total.formatted() + " 토큰")
                        .layoutPriority(1)
                } else {
                    Text("기록 없음").foregroundStyle(secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .accessibilityElement(children: .combine)
            ForEach(quotas, id: \.minutes) { quota in
                LimitDetail(value: quota, tint: tint, now: report.now)
            }
            if quotas.isEmpty, agent == .claude, model.claudeLinked, model.claudeNotice == nil {
                notice("한도 수신 대기 중이에요. Claude Code에서 /usage를 열어 보세요.")
            }
        }
    }

    private func bucket(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(secondary)
            Text(Amount.compact(value)).font(.system(.body, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " " + value.formatted() + " 토큰")
        .help(value.formatted() + " 토큰")
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "info.circle").font(.callout)
            .foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
    }
}
