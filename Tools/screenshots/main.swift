import AppKit
import SwiftUI

// Renders the real views with sample accounts, in a temporary folder, for the
// guide. Nothing here starts the relay, reads a login or touches a profile.
let fm = FileManager.default
let temporary = fm.temporaryDirectory.appending(path: "graft-shots-\(UUID().uuidString)")
try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
Graft.applicationSupportOverride = temporary
Installer.installDirectoryOverride = temporary.appending(path: "Applications")
Installer.registersWithLaunchServices = false
Graft.runningClaudesOverride = { [] }
CommandLineEnvironment.settingsFileOverride = temporary.appending(path: "claude-settings.json")
Graft.claudeConfigFileOverride = temporary.appending(path: "claude.json")
Shared.usage.mayPromptUnasked = false
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "shots"

var client = Shortcut(name: "Client work", source: .own)
client.installedName = "Client work"
client.iconPreset = Shortcut.IconPreset.allCases.dropFirst(3).first ?? client.iconPreset
Shared.store.shortcuts = [client]

func account(_ id: String, _ email: String) -> PoolAccount {
    PoolAccount(id: UsagePoolController.accountPrefix + id, accountUuid: id, email: email, organizationName: nil,
                scopes: ["user:inference"], expires: Date().addingTimeInterval(3e7), added: Date(), sealed: "")
}
let second = account("second", "you+2@tradeengage.com")
let third = account("third", "you+3@tradeengage.com")
try fm.createDirectory(at: UsagePool.accountsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
try JSONEncoder().encode([second, third]).write(to: UsagePool.accountsFile)
try JSONEncoder().encode(UsageSharing(lenders: [
    UsagePoolController.mainKey: [second.id, third.id],
    UsagePoolController.commandLineKey: [second.id, third.id],
])).write(to: UsagePool.settingsFile)
Shared.usagePool.attach(store: Shared.store, usage: Shared.usage)
Shared.usagePool.setForTesting(lending: [second.id: .ready, third.id: .ready], mainAddress: "you@tradeengage.com")

let now = Date()
func usage(_ five: Int, _ week: Int, resetIn minutes: Double) -> Graft.Usage {
    Graft.Usage(fiveHour: five, week: week, organization: nil, sampled: now,
                fiveHourReset: now.addingTimeInterval(minutes * 60), weekReset: now.addingTimeInterval(3 * 86400))
}
let entries = [
    UsageMonitor.Entry(name: "Claude", profile: Graft.mainProfile, usage: usage(94, 61, resetIn: 72),
                       isRunning: true, isLive: true, refreshed: now),
    UsageMonitor.Entry(name: "Client work", profile: client.profileDir, usage: usage(22, 35, resetIn: 190),
                       isRunning: false, shortcut: client.id, isLive: true, refreshed: now),
]
let accounts = [
    UsageMonitor.Entry(name: "you+2", profile: UsageMonitor.Entry.noProfile, usage: usage(31, 40, resetIn: 140),
                       isRunning: false, isLive: true, refreshed: now, account: second.id),
    UsageMonitor.Entry(name: "you+3", profile: UsageMonitor.Entry.noProfile, usage: usage(16, 22, resetIn: 250),
                       isRunning: false, isLive: true, refreshed: now, account: third.id),
]

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
func settle(_ seconds: Double = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func save(_ view: NSView, _ name: String) {
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    print("wrote \(out)/\(name).png")
}

func window<V: View>(_ view: V, size: NSSize, dark: Bool) -> NSWindow {
    let controller = NSHostingController(rootView: view
        .environmentObject(Shared.store).environmentObject(Shared.settings).environmentObject(Shared.usage))
    controller.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.contentViewController = controller
    window.setContentSize(size)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.title = "TradeEngage Graft"
    window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
    window.orderBack(nil)
    for _ in 0..<3 {
        Shared.usage.setEntriesForTesting(entries, accounts: accounts)
        settle()
    }
    return window
}

for dark in [false, true] {
    let suffix = dark ? "-dark" : ""
    let pages: [(String, UUID?)] = [("accounts", ContentView.accountsID), ("separate", client.id),
                                    ("lid-awake", ContentView.lidAwakeID), ("analytics", ContentView.analyticsID)]
    for (name, selection) in pages {
        let w = window(ContentView(selection: selection), size: NSSize(width: 920, height: 680), dark: dark)
        // A split view draws only on screen, so the window is captured from there.
        w.setFrameOrigin(NSPoint(x: 60, y: 60))
        w.orderFrontRegardless()
        settle(1.5)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", String(w.windowNumber), "\(out)/\(name)\(suffix).png"]
        try? shot.run()
        shot.waitUntilExit()
        print("wrote \(out)/\(name)\(suffix).png")
        w.orderOut(nil)
    }
    let menu = window(MenuBarContent(openMainWindow: {}), size: NSSize(width: 320, height: 560), dark: dark)
    if let hosting = menu.contentViewController?.view {
        let fitting = NSHostingController(rootView: MenuBarContent(openMainWindow: {})
            .environmentObject(Shared.store).environmentObject(Shared.settings).environmentObject(Shared.usage))
            .sizeThatFits(in: CGSize(width: 320, height: 2000))
        menu.setContentSize(NSSize(width: 320, height: fitting.height))
        settle()
        save(hosting, "dropdown" + suffix)
    }
}
try? fm.removeItem(at: temporary)
