import AppKit
import SwiftUI

struct DesktopSurface: View {
    let model: UsageModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let dimensions = model.mode.dimensions
        let content = MeterCard(summary: model.summary, now: model.summary?.updated ?? Date(),
                                size: model.mode.card, monochrome: false)
            .padding(model.mode == .small ? 16 : 18)
            .frame(width: dimensions.width, height: dimensions.height)
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

private final class DragSurface: NSHostingView<DesktopSurface> {
    var open: (() -> Void)?
    var moved: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { open?(); return }
        window?.performDrag(with: event)
        moved?()
    }
    override func rightMouseDown(with event: NSEvent) { open?() }
}

@MainActor
final class Desktop {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let defaults = UserDefaults.standard
    private let model: UsageModel
    private let surface: DragSurface

    init(model: UsageModel, open: @escaping () -> Void) {
        self.model = model
        surface = DragSurface(rootView: DesktopSurface(model: model))
        surface.open = open
        surface.sizingOptions = []
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.contentView = surface
        panel.title = "Agent Meter"
        surface.moved = { [weak self] in self?.savePosition() }
    }

    func update() {
        guard model.mode != .hidden, let main = NSScreen.main else { panel.orderOut(nil); return }
        let size = model.mode.dimensions
        let key = "anchor"
        let preferred = defaults.string(forKey: key).map(NSPointFromString)
        let screen = NSScreen.screens.first { s in preferred.map { s.frame.contains($0) } ?? false } ?? main
        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let point = preferred ?? CGPoint(x: area.minX + 10, y: area.maxY - 10)
        let x = max(area.minX, min(area.maxX - size.width, point.x))
        let y = max(area.minY, min(area.maxY - size.height, point.y - size.height))
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        panel.orderFrontRegardless()
    }

    private func savePosition() {
        let frame = panel.frame
        defaults.set(NSStringFromPoint(NSPoint(x: frame.minX, y: frame.maxY)), forKey: "anchor")
    }
}
