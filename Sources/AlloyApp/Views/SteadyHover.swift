import AppKit
import SwiftUI

/// Hover effects wait while a page scrolls under a still pointer and come back when the pointer moves, as in Safari
/// and Finder. Otherwise each card sliding under the pointer lifts and settles in turn, which made the library stutter
/// while scrolling, above all in full screen, where the pointer is always over the window.
@MainActor
enum HoverGate {
    private(set) static var scrolling = false
    private static var pointer = NSPoint.zero
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .mouseMoved, .leftMouseDragged]) { event in
            if event.type == .scrollWheel {
                scrolled()
            } else if scrolling {
                // Only a real move of the pointer counts, not one AppKit reports because the page moved under it.
                let now = NSEvent.mouseLocation
                if abs(now.x - pointer.x) > 2 || abs(now.y - pointer.y) > 2 { scrolling = false }
            }
            return event
        }
    }

    static func scrolled() {
        scrolling = true
        pointer = NSEvent.mouseLocation
    }
}

extension View {
    /// Sets `hovering` like `onHover`, except that nothing new lights up while the page is scrolling.
    func steadyHover(_ hovering: Binding<Bool>) -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active:
                if !hovering.wrappedValue, !HoverGate.scrolling { hovering.wrappedValue = true }
            case .ended:
                if hovering.wrappedValue { hovering.wrappedValue = false }
            }
        }
        .onAppear { HoverGate.start() }
    }
}
