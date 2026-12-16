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
    let sheet = window(CLIAccountSheet {}, size: NSSize(width: 440, height: 400), dark: false, bare: true)
    save(sheet.contentView!, "cli-account")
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
// The Analytics page on a sample week: the main account and both secondaries.
if !firstRun {
    func totals(_ cost: Double, _ tokens: Int) -> TokenTotals {
        TokenTotals(counts: TokenCounts(input: tokens / 50, output: tokens / 25, cacheWrite5m: tokens / 10,
                                        cacheRead: tokens - tokens / 50 - tokens / 25 - tokens / 10),
                    cost: cost, answers: tokens / 40_000)
    }
    let rows: [(TokenAccount, Double, Int)] = [(.account(UsagePoolController.mainKey), 182.4, 61_000_000),
                                              (.account(second.id), 241.7, 83_000_000),
                                              (.account(third.id), 96.3, 32_000_000)]
    var report = TokenReport()
    report.accounts = rows.map { TokenReport.Account(account: $0.0, totals: totals($0.1, $0.2)) }
    report.total = totals(rows.reduce(0) { $0 + $1.1 }, rows.reduce(0) { $0 + $1.2 })
    report.sessions = 48
    let calendar = Calendar.current
    for back in 0..<7 {
        let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: now)!)
        for (place, row) in rows.enumerated() {
            let weight = Double((back * 3 + place * 5) % 7 + 1) / 28
            report.days.append(TokenReport.Day(day: day, account: row.0,
                                               totals: totals(row.1 * weight, Int(Double(row.2) * weight))))
        }
    }
    report.days.sort { $0.day < $1.day }
    // Recorded since two days ago, so the 30-day figure says since when.
    let recordedFrom = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: now))!
    var savings = TokenSavings(since: recordedFrom.addingTimeInterval(15 * 3600))
    for back in 0..<3 {
        savings.days[calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: now))!] = 61.3 + Double(back) * 17
    }
    let seats = TokenUsageCenter.Seats(main: SeatWeek(account: .account(UsagePoolController.mainKey)),
                                       others: [SeatWeek(account: .account(second.id)), SeatWeek(account: .account(third.id))])
    let center = TokenUsageCenter(sample: report, savings: savings, seats: seats)
    let team = TeamData(sample: TeamData.Figures(seatPrice: 125, seats: 25, installs: 9, months: [
        TeamData.Month(month: "2026-12", value: 14_820, tokens: 4_900_000_000, extra: 1_310, paid: 2_420, seats: 25, installs: 9),
        TeamData.Month(month: "2026-11", value: 26_140, tokens: 8_800_000_000, extra: 0, paid: 4_800, seats: 24, installs: 9),
        TeamData.Month(month: "2026-10", value: 9_380, tokens: 3_100_000_000, extra: 0, paid: 2_000, seats: 10, installs: 4),
    ], days: (0..<30).map { back in
        let date = calendar.date(byAdding: .day, value: back - 29, to: now)!
        let weekday = calendar.component(.weekday, from: date)
        let tokens = weekday == 1 || weekday == 7 ? 40_000_000 : 120_000_000 + (back * 37 % 9) * 30_000_000
        return TeamData.Day(date: TeamReport.dayString(date), value: Double(tokens) / 330_000, tokens: tokens,
                            extra: back >= 27 ? Double(tokens) / 900_000 : 0, installs: 9)
    }, extraSince: TeamReport.dayString(recordedFrom), updated: nil))
    let page = window(TokenUsageView(center: center, team: team, scope: .personal), size: NSSize(width: 720, height: 640),
                      dark: false, bare: true)
    save(page.contentView!, "analytics")
    let teamPage = window(TokenUsageView(center: center, team: team, scope: .team), size: NSSize(width: 720, height: 700),
                          dark: false, bare: true)
    save(teamPage.contentView!, "analytics-team")
    let lid = window(LidAwakeView(), size: NSSize(width: 560, height: 360), dark: false, bare: true)
    save(lid.contentView!, "lid-awake")
    // The whole window, title bar and toolbar included, on three pages.
    NSApp.applicationIconImage = NSImage(contentsOfFile: CommandLine.arguments[0]
        .replacingOccurrences(of: "build.noindex/screenshots/shots", with: "Resources/AppIcon.icns"))
    let sidebar = window(VStack(spacing: 0) {
        SidebarBrand()
        List {
            Label("Accounts", systemImage: "person.2")
            Label("Analytics", systemImage: "chart.bar")
            Label("Lid Awake", systemImage: "laptopcomputer")
            Label("Settings", systemImage: "gearshape")
            Section("Separate Claudes") { Label("Client work", systemImage: "app") }
        }
        .listStyle(.sidebar)
    }.padding(.top, 12), size: NSSize(width: 230, height: 300), dark: false, bare: true)
    save(sidebar.contentView!, "sidebar")
    let settingsPage = window(SettingsView(asPage: true), size: NSSize(width: 620, height: 520), dark: false, bare: true)
    save(settingsPage.contentView!, "settings")
    for (name, page) in [("window-analytics", ContentView.analyticsID), ("window-settings", ContentView.settingsID),
                         ("window-accounts", ContentView.accountsID)] {
        let whole = window(ContentView(selection: page, tokens: center), size: NSSize(width: 1000, height: 680), dark: false)
        settle(0.8)
        save(whole.contentView!.superview ?? whole.contentView!, name)
    }
}
try? fm.removeItem(at: temporary)
