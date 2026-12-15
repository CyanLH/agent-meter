import CoreGraphics

/// All geometry is in AppKit's global, bottom-left coordinate system.
enum MenuLayout {
    static func isMenuBarPoint(_ point: CGPoint, screen: CGRect, barHeight: CGFloat) -> Bool {
        // CGRect.contains excludes maxY, which is a valid click at the topmost pixel.
        point.x >= screen.minX && point.x < screen.maxX &&
            point.y >= screen.maxY - barHeight && point.y <= screen.maxY
    }

    static func frame(visible: CGRect, anchor: CGRect, size: CGSize) -> CGRect {
        let margin = min(8, visible.width / 4, visible.height / 4)
        let bounds = visible.insetBy(dx: margin, dy: margin)
        let width = min(size.width, bounds.width)
        let x = min(max(bounds.minX, (anchor.midX - width / 2).rounded()), bounds.maxX - width)
        let top = min(bounds.maxY, anchor.minY - margin)
        let height = min(size.height, max(0, top - bounds.minY))
        let y = max(bounds.minY, top - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    // A mirrored status item may report the primary display's coordinates.
    // Never reuse that display's Y offset when positioning on another screen.
    static func anchor(button: CGRect, screen: CGRect, click: CGPoint?, barHeight: CGFloat) -> CGRect {
        let height = max(barHeight, button.height)
        let top = screen.maxY
        let onBar = screen.contains(CGPoint(x: button.midX, y: button.midY))
            && abs(button.maxY - top) <= height
        if onBar && (click.map { button.insetBy(dx: -2, dy: -2).contains($0) } ?? true) {
            return button
        }
        return CGRect(x: click?.x ?? screen.maxX, y: top - height, width: 0, height: height)
    }
}
