import AppKit
import CoreGraphics

// capture <owner> <output.png> [title-substring] [seconds]
// Waits for an on-screen window of that app and captures just that window.
let args = CommandLine.arguments
let owner = args[1], out = args[2]
let title = args.count > 3 ? args[3] : ""
let deadline = Date().addingTimeInterval(Double(args.count > 4 ? args[4] : "20") ?? 20)
while Date() < deadline {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let match = list.first { info in
        (info[kCGWindowOwnerName as String] as? String) == owner
            && (title.isEmpty || ((info[kCGWindowName as String] as? String) ?? "").contains(title))
            && ((info[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0) > 80
    }
    if let id = match?[kCGWindowNumber as String] as? Int {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(id), out]
        try p.run(); p.waitUntilExit()
        print("captured \(owner) → \(out)")
        exit(0)
    }
    Thread.sleep(forTimeInterval: 0.5)
}
let names = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
    .compactMap { "\($0[kCGWindowOwnerName as String] ?? "?") / \($0[kCGWindowName as String] ?? "")" }
print("no window for \(owner); on screen: \(names)")
exit(1)
