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
MainAccount.commandLineOnlyOverride = false
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "shots"
/// "setup" renders the first run: no secondary accounts yet.
let firstRun = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "setup"

var client = Shortcut(name: "Client work", source: .own)
client.installedName = "Client work"
client.iconPreset = Shortcut.IconPreset.allCases.dropFirst(3).first ?? client.iconPreset
Shared.store.shortcuts = [client]

func account(_ id: String, _ email: String) -> PoolAccount {
    PoolAccount(id: UsagePoolController.accountPrefix + id, accountUuid: id, email: email, organizationName: nil,
                scopes: ["user:inference"], expires: Date().addingTimeInterval(3e7), added: Date(), sealed: "")
}
let second = account("second", "you.two@tradeengage.com")
let third = account("third", "you.three@tradeengage.com")
try fm.createDirectory(at: UsagePool.accountsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
try JSONEncoder().encode([second, third]).write(to: UsagePool.accountsFile)
try JSONEncoder().encode(firstRun ? UsageSharing() : UsageSharing(lenders: [
    UsagePoolController.mainKey: [second.id, third.id],
    UsagePoolController.commandLineKey: [second.id, third.id],
])).write(to: UsagePool.settingsFile)
Shared.usagePool.attach(store: Shared.store, usage: Shared.usage)
let lendingReady: [String: UsagePoolController.Lending] = [second.id: .ready, third.id: .ready]
// Terminal signed in to the same account as the Claude app, as for most people.
Shared.usagePool.setForTesting(lending: lendingReady, mainAddress: "you@tradeengage.com",
                               commandLine: CommandLineLogin.Account(account: "main-account", organization: nil,
                                                                     email: "you@tradeengage.com", organizationName: nil))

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
    UsageMonitor.Entry(name: "you.two", profile: UsageMonitor.Entry.noProfile, usage: usage(31, 40, resetIn: 140),
                       isRunning: false, isLive: true, refreshed: now, account: second.id),
    UsageMonitor.Entry(name: "you.three", profile: UsageMonitor.Entry.noProfile, usage: usage(16, 22, resetIn: 250),
                       isRunning: false, isLive: true, refreshed: now, account: third.id),
]

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
func settle(_ seconds: Double = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func save(_ view: NSView, _ name: String) {
    view.layoutSubtreeIfNeeded()
    // Twice the points, so the guide stays sharp on a Retina screen.
    let size = view.bounds.size
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    print("wrote \(out)/\(name).png")
}

func window<V: View>(_ view: V, size: NSSize, dark: Bool, bare: Bool = false) -> NSWindow {
    let controller = NSHostingController(rootView: view
        .environmentObject(Shared.store).environmentObject(Shared.settings).environmentObject(Shared.usage))
    controller.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: bare ? [.borderless] : [.titled, .closable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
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

for dark in [false] {
    let suffix = dark ? "-dark" : ""
    let accountsWindow = window(AccountsPage(showClaude: { _ in }, newClaude: {}), size: NSSize(width: 440, height: 900),
                                dark: dark, bare: true)
    save(accountsWindow.contentView!, (firstRun ? "setup-" : "") + "accounts" + suffix)
    let menu = window(MenuBarContent(openMainWindow: {}), size: NSSize(width: 330, height: 560), dark: dark, bare: true)
    if let hosting = menu.contentViewController?.view {
        let fitting = NSHostingController(rootView: MenuBarContent(openMainWindow: {})
            .environmentObject(Shared.store).environmentObject(Shared.settings).environmentObject(Shared.usage))
            .sizeThatFits(in: CGSize(width: 330, height: 2000))
        menu.setContentSize(NSSize(width: 330, height: fitting.height))
        settle()
        save(hosting, (firstRun ? "setup-" : "") + "dropdown" + suffix)
    }
}
// Then Terminal on an account of its own, which the page and the menu name.
if !firstRun {
    Shared.usagePool.setForTesting(lending: lendingReady, mainAddress: "you@tradeengage.com",
                                   commandLine: CommandLineLogin.Account(account: "terminal-account", organization: nil,
                                                                         email: "you.personal@tradeengage.com",
                                                                         organizationName: nil))
    let accountsWindow = window(AccountsPage(showClaude: { _ in }, newClaude: {}), size: NSSize(width: 440, height: 900),
                                dark: false, bare: true)
    save(accountsWindow.contentView!, "terminal-accounts")
    let menu = window(MenuBarContent(openMainWindow: {}), size: NSSize(width: 330, height: 560), dark: false, bare: true)
    if let hosting = menu.contentViewController?.view {
        let fitting = NSHostingController(rootView: MenuBarContent(openMainWindow: {})
            .environmentObject(Shared.store).environmentObject(Shared.settings).environmentObject(Shared.usage))
            .sizeThatFits(in: CGSize(width: 330, height: 2000))
        menu.setContentSize(NSSize(width: 330, height: fitting.height))
        settle()
        save(hosting, "terminal-dropdown")
    }
}
try? fm.removeItem(at: temporary)
