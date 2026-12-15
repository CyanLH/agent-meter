import AppKit
import SwiftUI

@main @MainActor
final class AgentMeter: NSObject, NSApplicationDelegate {
    private let model = UsageModel()
    private let popover = NSPopover()
    private var status: NSStatusItem!
    private var desktop: Desktop?
    private var pendingOpen = false
    private var timer: Timer?

    static func main() {
        // A status line invocation must never open a GUI or start the log scanner.
        if CommandLine.arguments.count == 2 {
            let flag = CommandLine.arguments[1]
            if flag == "--claude-statusline" || flag == "--claude-statusline-pass" {
                signal(SIGPIPE, SIG_IGN)
                let forward = flag == "--claude-statusline-pass" && isatty(STDOUT_FILENO) == 0
                ClaudeStatusLine.consume(input: .standardInput, forwardingTo: forward ? .standardOutput : nil)
                return
            }
        }
        let app = NSApplication.shared
        let delegate = AgentMeter()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.image = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Agent Meter")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(toggleDetails)
        }
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: Details(model: model))
        desktop = Desktop(model: model) { [weak self] in self?.openDetails() }
        model.panelChanged = { [weak self] in self?.desktop?.update() }
        model.valueChanged = { [weak self] in self?.updateTitle() }
        desktop?.update()
        refresh()
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                           name: NSWorkspace.didWakeNotification, object: nil)
        for event in [NSNotification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: event, object: nil)
        }
        if pendingOpen { openDetails() }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { desktop?.update() }

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.scheme == "agentmeter" && $0.host == "usage" }) { openDetails() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDetails()
        return true
    }

    private func updateTitle() {
        guard let button = status?.button, let data = model.summary else { return }
        let total = data.today.tokens.total
        button.title = model.showValue && !data.found.isEmpty ? " " + Amount.compact(total) : ""
        button.toolTip = "Agent Meter · 오늘 " + total.formatted() + " 토큰"
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc private func refresh() { model.reload() }

    @objc private func toggleDetails() {
        if popover.isShown { popover.performClose(nil) } else { openDetails() }
    }

    private func openDetails() {
        guard let button = status?.button else { pendingOpen = true; return }
        pendingOpen = false
        if let last = model.summary?.updated, Date().timeIntervalSince(last) > 15 { refresh() }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
    }
}
