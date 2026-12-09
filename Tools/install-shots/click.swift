import AppKit
import CoreGraphics

// click <owner> <fx> <fy>: clicks at that fraction of the app's window.
let a = CommandLine.arguments
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
guard let info = list.first(where: { ($0[kCGWindowOwnerName as String] as? String) == a[1] }),
      let b = info[kCGWindowBounds as String] as? [String: Double] else { print("no window"); exit(1) }
let p = CGPoint(x: b["X"]! + b["Width"]! * Double(a[2])!, y: b["Y"]! + b["Height"]! * Double(a[3])!)
for type in [CGEventType.leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.1)
}
print("clicked \(a[1]) at \(p)")
