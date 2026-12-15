import CoreGraphics
import Testing
@testable import MeterCore

// Synthetic global AppKit coordinates. The portrait and laptop displays have
// different top edges and neither shares the main display's origin.
private let displays = [
    CGRect(x: -960, y: -280, width: 960, height: 1550),
    CGRect(x: 0, y: 48, width: 1600, height: 910),
    CGRect(x: 1600, y: 130, width: 1280, height: 714.5)
]

@Suite struct MenuLayoutTests {
    @Test(arguments: displays)
    func topPixelSelectsTheCorrectMenuBar(_ screen: CGRect) {
        let point = CGPoint(x: screen.midX, y: screen.maxY)
        #expect(displays.filter { MenuLayout.isMenuBarPoint(point, screen: $0, barHeight: 24) } == [screen])
        #expect(!MenuLayout.isMenuBarPoint(CGPoint(x: screen.midX, y: screen.midY), screen: screen, barHeight: 24))
    }

    @Test(arguments: displays)
    func mirroredStatusItemUsesTheClickedDisplay(_ screen: CGRect) {
        let primaryButton = CGRect(x: 1320, y: 934, width: 58, height: 24)
        let click = CGPoint(x: screen.midX, y: screen.maxY - 14)
        let anchor = MenuLayout.anchor(button: primaryButton, screen: screen, click: click, barHeight: 30)
        #expect(anchor.midX == click.x)
        #expect(anchor.maxY == screen.maxY)
        #expect(anchor.minY <= screen.maxY - 30)
    }

    @Test func actualButtonKeepsItsCenterEvenForAnOffCenterClick() {
        let screen = CGRect(x: 320, y: -520, width: 1440, height: 900)
        let button = CGRect(x: 1480, y: screen.maxY - 24, width: 72, height: 24)
        let click = CGPoint(x: button.minX + 4, y: button.midY)
        #expect(MenuLayout.anchor(button: button, screen: screen, click: click, barHeight: 24) == button)
        #expect(MenuLayout.anchor(button: button, screen: screen, click: nil, barHeight: 24) == button)
    }

    @Test(arguments: displays)
    func switchingPagesKeepsTheTopEdgeAtTheStatusItem(_ visible: CGRect) {
        let anchor = CGRect(x: visible.midX + 75, y: visible.maxY, width: 62, height: 24)
        let usage = CGSize(width: 364, height: 620)
        let frame = MenuLayout.frame(visible: visible, anchor: anchor, size: usage)
        #expect(visible.contains(frame))
        #expect(frame.size == usage)
        #expect(abs(frame.midX - anchor.midX) <= 1)
        #expect(frame.maxY <= anchor.minY)
        #expect(anchor.minY - frame.maxY < 40)

        for height: CGFloat in [177, 224, 550, 620] {
            let size = CGSize(width: usage.width, height: height)
            let next = MenuLayout.frame(visible: visible, anchor: anchor, size: size)
            #expect(next.size == size)
            #expect(next.maxY == frame.maxY)
            #expect(next.minX == frame.minX)
        }
    }

    @Test(arguments: displays, [false, true])
    func menuAtEitherCornerStaysOnItsDisplay(_ visible: CGRect, right: Bool) {
        let anchor = CGRect(x: (right ? visible.maxX : visible.minX) - 12,
                            y: visible.maxY + 12, width: 24, height: 24)
        let size = CGSize(width: 364, height: 550)
        let frame = MenuLayout.frame(visible: visible, anchor: anchor, size: size)
        #expect(visible.contains(frame))
        #expect(frame.size == size)
        let inset = right ? visible.maxX - frame.maxX : frame.minX - visible.minX
        #expect(inset >= 0 && inset < 40)
    }

    @Test(arguments: [
        CGRect(x: -320, y: 100, width: 320, height: 480),
        CGRect(x: 246, y: -460, width: 900, height: 450)
    ])
    func smallerDisplayLimitsOversizedContent(_ visible: CGRect) {
        // With auto-hide, the revealed menu bar can overlap the visible frame.
        let anchor = CGRect(x: visible.midX - 12, y: visible.maxY - 10, width: 24, height: 24)
        let desired = CGSize(width: 364, height: 1800)
        let frame = MenuLayout.frame(visible: visible, anchor: anchor, size: desired)
        #expect(visible.contains(frame))
        #expect(!frame.isEmpty)
        #expect(frame.width <= desired.width)
        #expect(frame.minX > visible.minX && frame.maxX < visible.maxX)
        #expect(frame.minY > visible.minY)
        #expect(frame.maxY <= anchor.minY)
        #expect(frame.height > visible.height / 2)
        let settings = MenuLayout.frame(visible: visible, anchor: anchor, size: CGSize(width: 364, height: 200))
        #expect(settings.maxY == frame.maxY)
    }
}
