import AppKit
import Foundation
import Testing
@testable import MeterCore

@Suite(.timeLimit(.minutes(1))) @MainActor
struct RefreshObserverTests {
    private let center = NotificationCenter()
    private let workspace = NotificationCenter()

    @Test func calendarDayChangeRefreshesOnMainActor() async {
        await expectRefresh(.NSCalendarDayChanged, from: center)
    }

    @Test func timeZoneChangeRefreshesOnMainActor() async {
        await expectRefresh(.NSSystemTimeZoneDidChange, from: center)
    }

    @Test func wakeRefreshesOnMainActor() async {
        await expectRefresh(NSWorkspace.didWakeNotification, from: workspace)
    }

    @Test func ignoresNotificationsFromTheWrongCenter() async {
        var calls = 0
        let observer = RefreshObserver(center: center, workspace: workspace) {
            calls += 1
        }
        defer { withExtendedLifetime(observer) {} }

        await post(.NSCalendarDayChanged, to: workspace)
        await post(.NSSystemTimeZoneDidChange, to: workspace)
        await post(NSWorkspace.didWakeNotification, to: center)
        #expect(calls == 0)
    }

    @Test func releasingObserverStopsRefreshes() async {
        var calls = 0
        var observer: RefreshObserver? = RefreshObserver(center: center, workspace: workspace) {
            calls += 1
        }
        let wasReleased = { [weak observer] in observer == nil }
        observer = nil
        #expect(wasReleased())

        await post(.NSCalendarDayChanged, to: center)
        await post(.NSSystemTimeZoneDidChange, to: center)
        await post(NSWorkspace.didWakeNotification, to: workspace)
        #expect(calls == 0)
    }

    private func expectRefresh(_ name: Notification.Name, from source: NotificationCenter) async {
        let (delivery, callback) = AsyncStream<Bool>.makeStream()
        var calls = 0
        let observer = RefreshObserver(center: center, workspace: workspace) {
            MainActor.assertIsolated()
            calls += 1
            callback.yield(Thread.isMainThread)
        }
        defer { withExtendedLifetime(observer) {} }
        #expect(calls == 0)
        await post(name, to: source)

        // Wait for the actual callback even if it takes another actor hop.
        // The deadline only terminates a missing delivery; success never waits for it.
        let deadline = DispatchWorkItem { callback.finish() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: deadline)
        defer { deadline.cancel() }
        var iterator = delivery.makeAsyncIterator()
        let onMainThread = await iterator.next()
        #expect(onMainThread == true)
        #expect(calls == 1)
    }

    private func post(_ name: Notification.Name, to source: NotificationCenter) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                source.post(name: name, object: nil)
                // Check ignored events after main-queue work enqueued by the post.
                DispatchQueue.main.async { done.resume() }
            }
        }
    }
}
