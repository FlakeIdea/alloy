// Posts mouse-moved events as a mouse does: each carries the mouse's own motion (delta), and the cursor's new place,
// which stops at the screen's edge while the motion goes on. For testing how a game under Wine reads mouse-look.
//   mousemoves <pattern> <repeats> <events-per-second>     pattern: "12,0;12,0;-1,0" (dx,dy per event)
import CoreGraphics
import Foundation
let args = CommandLine.arguments
guard args.count == 4, let repeats = Int(args[2]), let hz = Double(args[3]) else { print("usage: mousemoves <dx,dy;...> <repeats> <hz>"); exit(2) }
let steps: [(Double, Double)] = args[1].split(separator: ";").map { p in let v = p.split(separator: ",").map { Double($0) ?? 0 }; return (v[0], v.count > 1 ? v[1] : 0) }
let bounds = CGDisplayBounds(CGMainDisplayID())
guard CGPreflightPostEventAccess() else { print("no permission to post events"); exit(3) }
var sent = 0
let start = CGEvent(source: nil)!.location
for _ in 0..<repeats {
    for (dx, dy) in steps {
        let now = CGEvent(source: nil)!.location
        let to = CGPoint(x: min(max(now.x + dx, bounds.minX), bounds.maxX - 1), y: min(max(now.y + dy, bounds.minY), bounds.maxY - 1))
        guard let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved, mouseCursorPosition: to, mouseButton: .left) else { continue }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        e.post(tap: .cghidEventTap)
        sent += 1
        usleep(useconds_t(1_000_000 / hz))
    }
}
let end = CGEvent(source: nil)!.location
print("sent \(sent) events; cursor \(Int(start.x)),\(Int(start.y)) -> \(Int(end.x)),\(Int(end.y)); screen \(Int(bounds.width))x\(Int(bounds.height))")
