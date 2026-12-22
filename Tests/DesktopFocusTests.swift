import AppKit
import Testing
@testable import MeterCore

@Suite struct DesktopFocusTests {
    private let finder: pid_t = 41

    private func window(_ pid: pid_t, _ layer: Int, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: alpha)]
    }

    @Test func finderWindowAndDesktopAreDifferent() {
        let background = [window(123, 0), window(finder, -12), window(finder, 26)]
        #expect(DesktopFocus.desktopSelected(finder: finder, windows: background))
        #expect(!DesktopFocus.desktopSelected(finder: finder, windows: background + [window(finder, 0)]))
        #expect(DesktopFocus.desktopSelected(finder: finder, windows: [window(finder, 0, alpha: 0)]))
    }

    @Test func unavailableMetadataKeepsTheCardMonochrome() {
        #expect(!DesktopFocus.desktopSelected(finder: finder, windows: nil))
        #expect(!DesktopFocus.desktopSelected(finder: 0, windows: []))
        #expect(!DesktopFocus.desktopSelected(finder: finder, windows: [[kCGWindowOwnerPID as String: finder]]))
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor
struct DesktopFocusLifecycleTests {
    private let center = NotificationCenter()

    @MainActor private final class Probe {
        var state = DesktopFocus.Selection.otherApp
        var reads = 0

        func read() -> DesktopFocus.Selection {
            reads += 1
            return state
        }
    }

    private func send(_ event: Notification.Name) async {
        let center = center
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                center.post(name: event, object: nil)
                DispatchQueue.main.async { done.resume() }
            }
        }
    }

    @Test func activationSleepAndHidingRespectTheCardLifecycle() async {
        let probe = Probe()
        let focus = DesktopFocus(center: center, selection: probe.read)
        focus.setEnabled(true)
        #expect(!focus.inFront)
        probe.state = .desktop
        await send(NSWorkspace.didActivateApplicationNotification)
        #expect(focus.inFront)
        await send(NSWorkspace.screensDidSleepNotification)
        #expect(!focus.inFront)
        let asleep = probe.reads
        await send(NSWorkspace.activeSpaceDidChangeNotification)
        #expect(probe.reads == asleep)
        await send(NSWorkspace.screensDidWakeNotification)
        #expect(focus.inFront)
        probe.state = .finderWindow
        await send(NSWorkspace.activeSpaceDidChangeNotification)
        #expect(!focus.inFront)
        focus.setEnabled(false)
        let hidden = probe.reads
        probe.state = .desktop
        await send(NSWorkspace.didActivateApplicationNotification)
        #expect(probe.reads == hidden)
        #expect(!focus.inFront)
    }

    @Test func openingAndClosingFinderWithoutAnAppSwitch() async throws {
        let probe = Probe()
        probe.state = .desktop
        let focus = DesktopFocus(center: center, selection: probe.read)
        focus.setEnabled(true)
        #expect(focus.inFront)
        probe.state = .finderWindow
        for _ in 0..<50 where focus.inFront { try await Task.sleep(for: .milliseconds(40)) }
        #expect(!focus.inFront)
        probe.state = .desktop
        for _ in 0..<50 where !focus.inFront { try await Task.sleep(for: .milliseconds(40)) }
        #expect(focus.inFront)
        focus.setEnabled(false)
        #expect(!focus.inFront)
    }
}
