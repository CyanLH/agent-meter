import Observation
import ServiceManagement

@MainActor
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

@MainActor @Observable
final class LoginItem {
    private let service: any LoginItemService
    private var status: SMAppService.Status
    private(set) var notice: String?

    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
        status = service.status
    }

    var isEnabled: Bool { status == .enabled }
    var requiresApproval: Bool { status == .requiresApproval }

    func refresh() {
        status = service.status
        notice = nil
    }

    func setEnabled(_ enabled: Bool) {
        // System Settings can change the registration while the menu is open.
        refresh()
        guard enabled != isEnabled, !requiresApproval else { return }
        // A request can throw even if the user has already made the same
        // change. The resulting system status determines the switch and notice.
        if enabled {
            try? service.register()
        } else {
            try? service.unregister()
        }
        status = service.status
        guard enabled != isEnabled, !requiresApproval else { return }
        if status == .notFound {
            notice = "앱을 찾을 수 없어요. 응용 프로그램 폴더에서 Agent Meter를 다시 열어 주세요."
        } else {
            notice = enabled
                ? "자동 실행을 켤 수 없어요. 시스템 설정에서 로그인 항목을 확인해 주세요."
                : "자동 실행을 끌 수 없어요. 시스템 설정에서 로그인 항목을 확인해 주세요."
        }
    }

    func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
