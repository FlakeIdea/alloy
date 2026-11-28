import AppKit

/// Smooth scrolling for mouse wheels. A trackpad moves a page a little on every frame, but a wheel sends separate
/// notches, and SwiftUI's scroll views jump the whole way on each one and then sit still until the next, which looks
/// like stutter. Here each notch moves the page the same distance, eased over a few frames. Trackpads, Magic Mouse,
/// sideways scrolling and Reduce Motion are left exactly as they were.
@MainActor
enum SmoothWheel {
    private static var monitor: Any?
    private static var animations: [ObjectIdentifier: Glide] = [:]

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown]) { event in
            if event.type == .leftMouseDown { stopAll(); return event }
            return handle(event) ? nil : event
        }
    }

    #if DEBUG
    /// For the scroll timing aid, whose made-up wheel events don't belong to a window.
    static func deliver(_ event: NSEvent, to window: NSWindow) {
        if !handle(event, in: window) { window.sendEvent(event) }
    }
    #endif

    /// True when the notch was taken over.
    private static func handle(_ event: NSEvent, in fallback: NSWindow? = nil) -> Bool {
        guard !event.hasPreciseScrollingDeltas, event.phase.isEmpty, event.momentumPhase.isEmpty,
              event.scrollingDeltaY != 0, event.scrollingDeltaX == 0, !event.modifierFlags.contains(.shift),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window = event.window ?? fallback, let content = window.contentView,
              let scroll = verticalScrollView(at: content.convert(event.window == nil ? window.convertPoint(fromScreen: event.locationInWindow)
                                                                                      : event.locationInWindow, from: nil), in: content)
        else {
            if event.hasPreciseScrollingDeltas { stopAll() }
            return false
        }
        HoverGate.scrolled()
        let glide = animations[ObjectIdentifier(scroll)] ?? Glide(scroll: scroll) { animations[ObjectIdentifier(scroll)] = nil }
        animations[ObjectIdentifier(scroll)] = glide
        // The distance AppKit would have moved for this notch (including its acceleration for a fast spin).
        let distance = event.scrollingDeltaY * max(scroll.verticalLineScroll, 10)
        glide.add(scroll.documentView?.isFlipped == false ? distance : -distance)
        return true
    }

    private static func stopAll() {
        for glide in animations.values { glide.stop() }
        animations.removeAll()
    }

    /// The innermost scroll view under the pointer that can scroll up and down (rows that scroll sideways are skipped).
    private static func verticalScrollView(at point: NSPoint, in content: NSView) -> NSScrollView? {
        var view = content.hitTest(point)
        while let current = view {
            if let scroll = current as? NSScrollView, let document = scroll.documentView,
               document.frame.height > scroll.contentView.bounds.height + 1 {
                return scroll
            }
            view = current.superview
        }
        return nil
    }
}

/// One page easing toward where the notches so far have sent it.
@MainActor
private final class Glide: NSObject {
    private weak var scroll: NSScrollView?
    private var target: CGFloat
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private let finished: () -> Void

    init(scroll: NSScrollView, finished: @escaping () -> Void) {
        self.scroll = scroll
        self.target = scroll.contentView.bounds.origin.y
        self.finished = finished
        super.init()
    }

    func add(_ distance: CGFloat) {
        guard let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let insets = clip.contentInsets
        let lowest = -insets.top
        let highest = max(lowest, document.frame.height - clip.bounds.height + insets.bottom)
        target = min(max(target + distance, lowest), highest)
        if link == nil {
            link = scroll.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll else { stop(); return }
        let clip = scroll.contentView
        let now = link.timestamp
        let elapsed = lastTime.map { now - $0 } ?? (link.targetTimestamp - link.timestamp)
        lastTime = now
        let current = clip.bounds.origin.y
        let remaining = target - current
        if abs(remaining) < 0.5 {
            move(to: target)
            stop()
            return
        }
        // Covers most of the way in about a tenth of a second, slowing as it arrives, at any refresh rate.
        let fraction = 1 - exp(-elapsed / 0.045)
        move(to: current + remaining * fraction)
    }

    private func move(to y: CGFloat) {
        guard let scroll else { return }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    func stop() {
        link?.invalidate()
        link = nil
        lastTime = nil
        finished()
    }
}
