import AppKit
import Observation

/// A nonactivating panel never becomes key. A Finder window and the desktop
/// also share a process, so an application switch alone isn't sufficient.
@MainActor @Observable
final class DesktopFocus: NSObject {
    enum Selection {
        case otherApp, finderWindow, desktop
    }

    private(set) var inFront = false
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var checks: Task<Void, Never>?
    @ObservationIgnored private let selection: @MainActor () -> Selection

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter,
         selection: @escaping @MainActor () -> Selection = DesktopFocus.currentSelection) {
        self.selection = selection
        super.init()
        for event in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                      NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                      NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(changed(_:)), name: event, object: nil)
        }
    }

    func setEnabled(_ show: Bool) {
        enabled = show
        refresh()
    }

    @objc private nonisolated func changed(_ notification: Notification) {
        let name = notification.name
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch name {
            case NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification:
                suspended = true
            case NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification:
                suspended = false
            default:
                break
            }
            refresh()
        }
    }

    private func refresh() {
        checks?.cancel()
        checks = nil
        guard update() else { return }
        // Opening or closing a Finder window doesn't necessarily switch apps.
        checks = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(450), tolerance: .milliseconds(70)) }
                catch { return }
                guard !Task.isCancelled, self?.update() == true else { return }
            }
        }
    }

    private func update() -> Bool {
        let state = enabled && !suspended ? selection() : .otherApp
        if inFront != (state == .desktop) { inFront = state == .desktop }
        return state != .otherApp
    }

    private static func currentSelection() -> Selection {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.finder" else { return .otherApp }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]]
        return desktopSelected(finder: app.processIdentifier, windows: windows) ? .desktop : .finderWindow
    }

    nonisolated static func desktopSelected(finder: pid_t, windows: [[String: Any]]?) -> Bool {
        guard finder > 0, let windows else { return false }
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == finder {
            guard let layer = window[kCGWindowLayer as String] as? Int else { return false }
            if layer == 0, (window[kCGWindowAlpha as String] as? Double ?? 1) > 0 {
                return false
            }
        }
        return true
    }
}
