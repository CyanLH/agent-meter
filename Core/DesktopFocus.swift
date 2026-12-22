import AppKit
import Observation

/// The card and menu are nonactivating panels. Neither can rely on the
/// foreground app alone to reflect a user's interaction with Agent Meter.
@MainActor @Observable
final class DesktopFocus: NSObject {
    enum Selection {
        case otherApp, finderWindow, desktop
    }

    private(set) var inFront = false
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var hovered = false
    @ObservationIgnored private var menuActive = false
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
        if !show { hovered = false }
        refresh()
    }

    func setHovered(_ inside: Bool) {
        guard enabled, !suspended, hovered != inside else { return }
        hovered = inside
        refresh()
    }

    func setMenuActive(_ active: Bool) {
        guard menuActive != active else { return }
        menuActive = active
        refresh()
    }

    @objc private nonisolated func changed(_ notification: Notification) {
        let name = notification.name
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch name {
            case NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification:
                suspended = true
                hovered = false
            case NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification:
                suspended = false
            default:
                break
            }
            refresh(afterSwitch: name == NSWorkspace.didActivateApplicationNotification ||
                    name == NSWorkspace.activeSpaceDidChangeNotification)
        }
    }

    private func refresh(afterSwitch: Bool = false) {
        checks?.cancel()
        checks = nil
        guard !suspended, enabled, !hovered, !menuActive else {
            setColor(!suspended && (menuActive || (enabled && hovered)))
            return
        }
        // The workspace can post a switch before frontmostApplication settles.
        guard update() || afterSwitch else { return }
        // Opening or closing a Finder window doesn't necessarily switch apps.
        checks = Task { @MainActor [weak self] in
            var delay: Duration = afterSwitch ? .milliseconds(120) : .milliseconds(450)
            while !Task.isCancelled {
                do { try await Task.sleep(for: delay, tolerance: .milliseconds(50)) }
                catch { return }
                guard !Task.isCancelled, self?.update() == true else { return }
                delay = .milliseconds(450)
            }
        }
    }

    private func setColor(_ active: Bool) {
        if inFront != active { inFront = active }
    }

    private func update() -> Bool {
        let state = selection()
        setColor(state == .desktop)
        return state != .otherApp
    }

    private static func currentSelection() -> Selection {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.finder" else { return .otherApp }
        // Use the actual topmost hit in AppKit screen coordinates, even on a
        // display above or to the left of the main display.
        let hit = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        return desktopSelected(finder: app.processIdentifier, windows: windows, hit: hit) ? .desktop : .finderWindow
    }

    nonisolated static func desktopSelected(finder: pid_t, windows: [[String: Any]]?, hit: Int = 0) -> Bool {
        guard finder > 0, let windows else { return false }
        var hasWindow = false
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == finder {
            guard let layer = window[kCGWindowLayer as String] as? Int else { return false }
            guard (window[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            if hit > 0, window[kCGWindowNumber as String] as? Int == hit,
               layer == CGWindowLevelForKey(.desktopIconWindow) {
                return true
            }
            if layer == 0 { hasWindow = true }
        }
        return !hasWindow
    }
}
