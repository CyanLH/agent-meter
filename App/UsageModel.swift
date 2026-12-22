import Foundation
import SwiftUI
import WidgetKit

enum PanelMode: Int, CaseIterable, Identifiable {
    case hidden, small, medium, large
    var id: Self { self }

    var name: String {
        switch self {
        case .hidden: "끄기"
        case .small: "작게"
        case .medium: "중간"
        case .large: "크게"
        }
    }

    var card: MeterSize {
        switch self {
        case .hidden, .medium: .medium
        case .small: .small
        case .large: .large
        }
    }

    var dimensions: CGSize {
        switch self {
        case .hidden, .medium: CGSize(width: 344, height: 164)
        case .small: CGSize(width: 164, height: 164)
        case .large: CGSize(width: 344, height: 344)
        }
    }
}

@MainActor @Observable
final class UsageModel {
    let focus = DesktopFocus()
    let loginItem = LoginItem()
    var summary: Summary?
    var busy = false
    var writeFailed = false
    private(set) var claudeLinked = false
    private(set) var claudeNotice: String?
    var mode = PanelMode(rawValue: UserDefaults.standard.object(forKey: "panel") as? Int ?? 2) ?? .medium {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "panel")
            panelChanged?()
        }
    }
    var showValue = UserDefaults.standard.object(forKey: "menuValue") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showValue, forKey: "menuValue")
            valueChanged?()
        }
    }

    @ObservationIgnored var panelChanged: (() -> Void)?
    @ObservationIgnored var valueChanged: (() -> Void)?
    @ObservationIgnored private var lastReload = Date.distantPast
    @ObservationIgnored private var forceReloadPending = false
    @ObservationIgnored private let scanner: UsageScanner
    @ObservationIgnored private let claudeIntegration = ClaudeIntegration.currentUser

    init() {
        let path = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        scanner = UsageScanner(codexHome: path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : nil,
                               claudeHome: claudeIntegration.settings.deletingLastPathComponent())
        claudeLinked = claudeIntegration.isLinked
    }

    func setClaudeLinked(_ enabled: Bool) {
        claudeNotice = nil
        do {
            try claudeIntegration.setLinked(enabled)
            claudeLinked = claudeIntegration.isLinked
            if !claudeLinked {
                do { try ClaudeLimits.clear() }
                catch { claudeNotice = "연동은 껐지만 저장된 한도 수치를 지우지 못했어요." }
            }
        } catch {
            claudeLinked = claudeIntegration.isLinked
            claudeNotice = "Claude Code 설정을 변경할 수 없어요. 설정 파일 권한과 상태줄 명령을 확인해 주세요."
        }
        reload(force: true)
    }

    func reload(force: Bool = false) {
        if force { forceReloadPending = true }
        guard !busy else { return }
        busy = true
        Task(priority: .utility) {
            // A scan that started before midnight may still be reading yesterday's data.
            var next: Summary
            var forceTimeline: Bool
            repeat {
                forceTimeline = forceReloadPending
                forceReloadPending = false
                next = await scanner.scan()
            } while forceReloadPending
            claudeLinked = claudeIntegration.isLinked
            if !claudeLinked { next.quotas.removeAll { $0.agent == .claude } }
            let windowsChanged = summary?.quotas.elementsEqual(next.quotas) {
                $0.agent == $1.agent && $0.minutes == $1.minutes
            } != true
            let changed = summary?.hasSameMetrics(as: next) != true
            summary = next
            busy = false
            valueChanged?()
            do {
                try SummaryFile.write(next)
                writeFailed = false
                let seconds = next.updated.timeIntervalSince(lastReload)
                if forceTimeline || windowsChanged || seconds >= 900 || (changed && seconds >= 300) {
                    WidgetCenter.shared.reloadTimelines(ofKind: SummaryFile.kind)
                    lastReload = next.updated
                }
            } catch {
                writeFailed = true
            }
        }
    }
}
