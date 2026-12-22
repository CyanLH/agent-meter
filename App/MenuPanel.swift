import AppKit
import SwiftUI

struct MenuSurface: View {
    let model: UsageModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Details(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if reduceTransparency || contrast == .increased {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    // Keep labels legible over bright and dark windows without the card's blue gradient.
                    let wash = scheme == .dark ? Color.black.opacity(0.44) : Color.white.opacity(0.36)
                    wash.glassEffect(.regular, in: MeterGlass.outline)
                }
            }
            // Keep the glass effect's shadow inside the panel. AppKit draws the outer shadow.
            .clipShape(MeterGlass.outline)
    }
}

/// A menu belongs to the display that received the click. Its frame is independent
/// of the height SwiftUI reports when switching pages or refreshing the summary.
@MainActor
final class MenuPanel: NSPanel {
    private weak var focus: DesktopFocus?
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

        focus = model.focus
        focus?.setMenuActive(true)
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

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        focus?.setMenuActive(false)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }
}
