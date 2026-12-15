import AppKit
import SwiftUI

private struct MenuSurface: View {
    let model: UsageModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let content = Details(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

/// A menu belongs to the display that received the click. Its frame is independent
/// of the height SwiftUI reports when switching pages or refreshing the summary.
@MainActor
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Agent Meter"
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    private func barHeight(on screen: NSScreen) -> CGFloat {
        max(NSStatusBar.system.thickness, screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    func present(model: UsageModel, button: NSStatusBarButton, click: CGPoint?) {
        let clicked = click.flatMap { point in
            NSScreen.screens.first { MenuLayout.isMenuBarPoint(point, screen: $0.frame, barHeight: barHeight(on: $0)) }
        }
        guard let display = clicked ?? button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if click != nil, isVisible, screen == display {
            orderOut(nil)
            return
        }
        let buttonFrame = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let anchor = MenuLayout.anchor(button: buttonFrame, screen: display.frame,
                                       click: clicked == nil ? nil : click, barHeight: barHeight(on: display))
        let visible = display.visibleFrame
        let width = min(364, max(1, visible.width - 16))
        let measurement = NSHostingView(rootView: Details(model: model, measuring: true).frame(width: width))
        let size = CGSize(width: width, height: max(410, ceil(measurement.fittingSize.height)))
        let rect = MenuLayout.frame(visible: visible, anchor: anchor, size: size)
        guard !rect.isEmpty else { return }

        // A new host gives every opening a fresh usage page and scroll position.
        let host = NSHostingView(rootView: MenuSurface(model: model))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = CGRect(origin: .zero, size: rect.size)
        contentView = host
        setFrame(rect, display: false)
        makeKeyAndOrderFront(nil)
    }

    func fitToScreen() {
        guard isVisible, let display = screen ?? NSScreen.main else { return }
        let top = display.frame.maxY - barHeight(on: display)
        let anchor = CGRect(x: frame.midX, y: top, width: 0, height: 0)
        let rect = MenuLayout.frame(visible: display.visibleFrame, anchor: anchor, size: frame.size)
        if !rect.isEmpty { setFrame(rect, display: true) }
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }
}
