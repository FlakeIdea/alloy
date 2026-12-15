import AppKit

/// Alloy's scroll bar: a slim rounded thumb with no track, brighter under the pointer. With a mouse attached macOS
/// draws its wide scroll bar with a light track, which sits badly on Alloy's dark, art-backed pages.
final class SlimScroller: NSScroller {
    private var hovering = false
    private var tracking: NSTrackingArea?

    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 12 }

    override func draw(_ dirtyRect: NSRect) { drawKnob() }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.height > 0, knob.width > 0 else { return }
        let vertical = bounds.height >= bounds.width
        let thickness: CGFloat = hovering ? 8 : 6
        let thumb = vertical
            ? NSRect(x: bounds.maxX - thickness - 3, y: knob.minY + 3, width: thickness, height: max(knob.height - 6, 24))
            : NSRect(x: knob.minX + 3, y: bounds.maxY - thickness - 3, width: max(knob.width - 6, 24), height: thickness)
        NSColor.white.withAlphaComponent(hovering ? 0.5 : 0.28).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: thickness / 2, yRadius: thickness / 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
}

/// Gives every scroll view in Alloy's windows the slim scroll bar. SwiftUI makes its scroll views itself, so they are
/// found in the window as they appear (a walk of the window's views, at most a few times a second).
@MainActor
enum SlimScrollBars {
    private static var observer: Any?
    private static var lastWalk: [ObjectIdentifier: CFTimeInterval] = [:]

    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { apply(to: window) }
        }
    }

    private static func apply(to window: NSWindow) {
        guard let content = window.contentView, window.isVisible else { return }
        let now = CACurrentMediaTime(), id = ObjectIdentifier(window)
        if let last = lastWalk[id], now - last < 0.25 { return }
        lastWalk[id] = now
        var stack: [NSView] = [content]
        while let view = stack.popLast() {
            if let scroll = view as? NSScrollView {
                // Over the page, not beside it: with a mouse attached macOS otherwise keeps a strip of the window for
                // the scroll bar, which cuts a page's background picture short of the window's edge.
                if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
                // Pages hide SwiftUI's vertical bar so no strip is kept for it; one taller than its view gets the slim
                // bar back here (drawn over the page, so the page keeps its full width).
                if !scroll.hasVerticalScroller, let document = scroll.documentView,
                   document.frame.height > scroll.contentView.bounds.height + 1 {
                    scroll.hasVerticalScroller = true
                }
                if scroll.hasVerticalScroller, !(scroll.verticalScroller is SlimScroller) { scroll.verticalScroller = SlimScroller() }
                if scroll.hasHorizontalScroller, !(scroll.horizontalScroller is SlimScroller) { scroll.horizontalScroller = SlimScroller() }
            }
            stack.append(contentsOf: view.subviews)
        }
    }
}
