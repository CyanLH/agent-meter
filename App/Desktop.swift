import AppKit
import SwiftUI

struct DesktopSurface: View {
    let model: UsageModel

    var body: some View {
        DesktopCard(summary: model.summary, now: Date(), mode: model.mode, inFront: model.focus.inFront)
    }
}

struct DesktopCard: View {
    let summary: Summary?
    let now: Date
    let mode: PanelMode
    let inFront: Bool

    var body: some View {
        MeterCard(summary: summary, now: now, size: mode.card,
                  appearance: inFront ? .color : .monochrome)
            .padding(.horizontal, mode == .large ? 21 : (mode == .medium ? 19 : 16))
            .padding(.vertical, mode == .large ? 20 : 17)
            .frame(width: mode.dimensions.width, height: mode.dimensions.height)
            .modifier(MeterGlass(inFront: inFront))
    }
}

struct MeterGlass: ViewModifier {
    static let outline = RoundedRectangle(cornerRadius: 27, style: .continuous)
    let inFront: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = Self.outline
        let opaque = reduceTransparency || contrast == .increased
        let shadow = Color(red: 0.05, green: 0.13, blue: 0.19)
        content.background {
            if opaque {
                shape.fill(shadow)
            } else {
                shape.fill(shadow.opacity(scheme == .dark ? 0.26 : 0.49))
                    .glassEffect(.regular, in: shape)
            }
            CardSky(opaque: opaque)
                .clipShape(shape).opacity(inFront ? 1 : 0)
        }
        .overlay {
            shape.strokeBorder(.linearGradient(colors: [.white.opacity(0.54), .white.opacity(0.04), .white.opacity(0.25)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.65)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: inFront)
    }
}

private final class DragSurface: NSHostingView<DesktopSurface> {
    var open: (() -> Void)?
    var moved: (() -> Void)?
    private lazy var hoverArea = NSTrackingArea(rect: .zero,
        options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
        owner: self, userInfo: nil)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(hoverArea) { addTrackingArea(hoverArea) }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === hoverArea { updateHover() }
        else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === hoverArea { rootView.model.focus.setHovered(false) }
        else { super.mouseExited(with: event) }
    }

    func updateHover() {
        let target = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        rootView.model.focus.setHovered(target > 0 && target == window?.windowNumber)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { open?(); return }
        rootView.model.focus.setHovered(true)
        window?.performDrag(with: event)
        updateHover()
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
        model.focus.setEnabled(model.mode != .hidden)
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
        surface.updateHover()
    }

    private func savePosition() {
        let frame = panel.frame
        defaults.set(NSStringFromPoint(NSPoint(x: frame.minX, y: frame.maxY)), forKey: "anchor")
    }
}
