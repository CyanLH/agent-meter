import AppKit

@MainActor
final class RefreshObserver: NSObject {
    private let refresh: @MainActor () -> Void

    init(center: NotificationCenter = .default,
         workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         refresh: @escaping @MainActor () -> Void) {
        self.refresh = refresh
        super.init()
        for event in [NSNotification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            center.addObserver(self, selector: #selector(systemChanged(_:)), name: event, object: nil)
        }
        workspace.addObserver(self, selector: #selector(systemChanged(_:)),
                              name: NSWorkspace.didWakeNotification, object: nil)
    }

    // The calendar can post its midnight notification from a background queue.
    @objc private nonisolated func systemChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
}
