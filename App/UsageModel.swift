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
    var summary: Summary?
    var busy = false
    var writeFailed = false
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
    @ObservationIgnored private let scanner: UsageScanner

    init() {
        let environment = ProcessInfo.processInfo.environment
        func configured(_ name: String) -> URL? {
            guard let path = environment[name], path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        scanner = UsageScanner(codexHome: configured("CODEX_HOME"), claudeHome: configured("CLAUDE_CONFIG_DIR"))
    }

    func reload(manual: Bool = false) {
        guard !busy else { return }
        busy = true
        Task(priority: .utility) {
            let next = await scanner.scan()
            let changed = summary?.hasSameMetrics(as: next) != true
            summary = next
            busy = false
            valueChanged?()
            do {
                try SummaryFile.write(next)
                writeFailed = false
                let seconds = next.updated.timeIntervalSince(lastReload)
                if manual || seconds >= 900 || (changed && seconds >= 300) {
                    WidgetCenter.shared.reloadTimelines(ofKind: SummaryFile.kind)
                    lastReload = next.updated
                }
            } catch {
                writeFailed = true
            }
        }
    }
}
