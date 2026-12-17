// Alloy test tool: waits for a window whose owner or title contains $1, waits $2 s more, captures it to $3.
import CoreGraphics
import Foundation
let a = CommandLine.arguments
let needle = a[1].lowercased(), delay = Double(a[2])!, out = a[3]
let end = Date().addingTimeInterval(60)
while Date() < end {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    if let w = list.first(where: { (($0["kCGWindowOwnerName"] as? String ?? "") + " " + ($0["kCGWindowName"] as? String ?? "")).lowercased().contains(needle) }) {
        let id = w["kCGWindowNumber"] as! Int
        print("window \(id) owner \(w["kCGWindowOwnerName"] ?? "") bounds \(w["kCGWindowBounds"] ?? "")")
        Thread.sleep(forTimeInterval: delay)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(id), out]; try! p.run(); p.waitUntilExit()
        print("captured"); exit(0)
    }
    Thread.sleep(forTimeInterval: 0.2)
}
print("no window"); exit(1)
