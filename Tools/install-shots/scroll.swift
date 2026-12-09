import AppKit
import CoreGraphics

// scroll <owner>: moves the pointer over the right half of that app's window and scrolls to the bottom.
let owner = CommandLine.arguments[1]
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
guard let info = list.first(where: { ($0[kCGWindowOwnerName as String] as? String) == owner }),
      let b = info[kCGWindowBounds as String] as? [String: Double] else { print("no window"); exit(1) }
let point = CGPoint(x: b["X"]! + b["Width"]! * 0.72, y: b["Y"]! + b["Height"]! * 0.6)
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
Thread.sleep(forTimeInterval: 0.3)
for _ in 0..<40 {
    CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -400, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.05)
}
print("scrolled")
