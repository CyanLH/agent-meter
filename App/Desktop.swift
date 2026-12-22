import AppKit
import SwiftUI

struct DesktopSurface: View {
    let model: UsageModel
    let focus: DesktopFocus

    var body: some View {
        DesktopCard(summary: model.summary, now: Date(), mode: model.mode, inFront: focus.inFront)
    }
}

struct DesktopCard: View {
    let summary: Summary?
    let now: Date
    let mode: PanelMode
    let inFront: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)
        let opaque = reduceTransparency || contrast == .increased
        let shadow = Color(red: 0.05, green: 0.13, blue: 0.19)
        ZStack {
            if opaque {
                shape.fill(shadow)
            } else {
                shape.fill(shadow.opacity(scheme == .dark ? 0.26 : 0.49))
                    .glassEffect(.regular, in: shape)
            }
            CardSky(opaque: opaque)
                .clipShape(shape).opacity(inFront ? 1 : 0)
            MeterCard(summary: summary, now: now, size: mode.card,
                      appearance: inFront ? .color : .monochrome)
                .padding(.horizontal, mode == .large ? 21 : (mode == .medium ? 19 : 16))
                .padding(.vertical, mode == .large ? 20 : 17)
        }
        .overlay {
            shape.strokeBorder(.linearGradient(colors: [.white.opacity(0.54), .white.opacity(0.04), .white.opacity(0.25)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.65)
        }
        .frame(width: mode.dimensions.width, height: mode.dimensions.height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: inFront)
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
    private let focus = DesktopFocus()
    private let surface: DragSurface

    init(model: UsageModel, open: @escaping () -> Void) {
        self.model = model
        surface = DragSurface(rootView: DesktopSurface(model: model, focus: focus))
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
        focus.setEnabled(model.mode != .hidden)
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
