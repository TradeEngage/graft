import AppKit
import Combine
import SwiftUI

/// The status item: a Claude mark and one figure, how much of the combined
/// five-hour room of the main account and the accounts connected to it is
/// spent. Everything else is in the dropdown.
///
/// Built with AppKit rather than SwiftUI's `MenuBarExtra`, which beside a
/// `WindowGroup` sent this version of SwiftUI into a rebuild loop.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var watches: Set<AnyCancellable> = []

    private let store: ShortcutStore
    private let settings: AppSettings
    private let usage: UsageMonitor
    private let openMainWindow: () -> Void

    init(store: ShortcutStore, settings: AppSettings, usage: UsageMonitor,
         openMainWindow: @escaping () -> Void) {
        self.store = store
        self.settings = settings
        self.usage = usage
        self.openMainWindow = openMainWindow
        super.init()

        settings.$showInMenuBar
            .receive(on: RunLoop.main)
            .sink { [weak self] wanted in wanted ? self?.install() : self?.remove() }
            .store(in: &watches)
        usage.$entries.combineLatest(usage.$accountEntries)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }
            .store(in: &watches)
        Shared.usagePool.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }
            .store(in: &watches)
        Shared.updater.$availableVersion
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }
            .store(in: &watches)
    }

    /// Whether there is actually something in the bar to go back to. An item
    /// macOS had no room for still reports itself visible.
    var isShowing: Bool {
        guard let window = item?.button?.window else { return false }
        let screens = NSScreen.screens
        return MenuBarPlacement.isReachable(window.frame, onAnyOf: screens.map(\.frame),
                                            notches: screens.compactMap(MenuBarPlacement.notch))
    }

    func install() {
        guard item == nil else { updateTitle(); return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.imagePosition = .imageLeading
        item.button?.image = ClaudeMark.image
        item.button?.setAccessibilityIdentifier("status-item")
        self.item = item
        updateTitle()
    }

    func remove() {
        popover.performClose(nil)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func updateTitle() {
        guard let button = item?.button else { return }
        let room = CombinedRoom.current()
        button.image = ClaudeMark.image
        button.title = room.map { " \($0.used)%" } ?? ""
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let summary = room.map {
            L10n.format("%1$ld%% of the combined 5-hour limit used, across %2$ld accounts", $0.used, $0.accounts)
        } ?? L10n.text("No usage reported yet")
        let update = Shared.updater.availableVersion != nil
        button.toolTip = update ? summary + "\n" + L10n.text("An update is ready") : summary
        button.setAccessibilityLabel("TradeEngage Graft. " + summary)
    }

    @objc private func togglePopover() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        usage.mayPromptUnasked = true
        usage.refresh(store, prompting: .onceIfShut, freshness: .recent)
        let content = MenuBarContent(openMainWindow: { [weak self] in
            self?.popover.performClose(nil)
            self?.openMainWindow()
        })
        .environmentObject(store)
        .environmentObject(settings)
        .environmentObject(usage)
        popover.contentViewController = NSHostingController(rootView: content)
        popover.behavior = .transient
        popover.delegate = self
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKey()
        window.setAccessibilityIdentifier(ControlSurface.dropdown)
        let name = L10n.text("TradeEngage Graft Menu")
        window.title = name
        window.setAccessibilityTitle(name)
        window.setAccessibilityParent(NSApp)
    }
}

/// How much of the five-hour room of the main account and its connected
/// accounts together is spent. Accounts with no five-hour limit, or no
/// current figure, are left out rather than counted as empty.
enum CombinedRoom {
    struct Room: Equatable {
        var used: Int
        var accounts: Int
    }

    static func combine(_ figures: [Int?]) -> Room? {
        let known = figures.compactMap { $0 }
        guard !known.isEmpty else { return nil }
        let spent = known.reduce(0) { $0 + min(max($1, 0), 100) }
        return Room(used: Int((Double(spent) / Double(known.count)).rounded()), accounts: known.count)
    }

    @MainActor static func current() -> Room? {
        combine(members().map { $0.entry?.currentUsage?.fiveHour })
    }

    struct Member {
        var key: String
        var name: String
        /// Main, Terminal, or the account's place in the order.
        var badge: String
        var entry: UsageMonitor.Entry?
    }

    /// The main account first, then Terminal's own login when it is an
    /// account of its own, then each connected one in the order it is used.
    @MainActor static func members() -> [Member] {
        let pool = Shared.usagePool
        let main = MainAccount.key
        let order = pool.order()
        let connected = pool.lenders(of: main)
            .sorted { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
        var members = [Member(key: main, name: MainAccount.name(), badge: L10n.text("Main"), entry: MainAccount.entry())]
        if !MainAccount.isCommandLineOnly, case .own(let email) = pool.terminalAccount {
            members.append(Member(key: UsagePoolController.commandLineKey, name: email,
                                  badge: L10n.text("Terminal"), entry: pool.terminalEntry))
        }
        for (index, key) in connected.enumerated() {
            members.append(Member(key: key, name: pool.address(of: key) ?? pool.name(of: key),
                                  badge: "\(index + 1)", entry: pool.entry(of: key)))
        }
        return members
    }
}

/// A plain starburst drawn as a template, so it follows the menu bar.
enum ClaudeMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.setStroke()
            for index in 0..<8 {
                let angle = CGFloat(index) * .pi / 4 + .pi / 8
                let path = NSBezierPath()
                path.lineWidth = 2
                path.lineCapStyle = .round
                path.move(to: NSPoint(x: center.x + cos(angle) * 1.6, y: center.y + sin(angle) * 1.6))
                path.line(to: NSPoint(x: center.x + cos(angle) * 6.8, y: center.y + sin(angle) * 6.8))
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TradeEngage Graft"
        return image
    }()
}

/// The account everything else lends to: Claude Desktop's when it is
/// installed, and otherwise Claude Code's own login in the terminal, for
/// someone who uses Claude only there.
enum MainAccount {
    /// Set by the screenshot harness, which runs where Claude Desktop is not installed.
    static var commandLineOnlyOverride: Bool?
    static var isCommandLineOnly: Bool {
        commandLineOnlyOverride ?? !FileManager.default.fileExists(atPath: Graft.claudeApp.path)
    }

    static var key: String { isCommandLineOnly ? UsagePoolController.commandLineKey : UsagePoolController.mainKey }

    @MainActor static func name() -> String {
        let pool = Shared.usagePool
        if isCommandLineOnly { return pool.commandLine?.email ?? L10n.text("Claude Code") }
        return pool.address(of: UsagePoolController.mainKey) ?? L10n.text("Main account")
    }

    @MainActor static func entry() -> UsageMonitor.Entry? {
        guard isCommandLineOnly else { return Shared.usage.entry(for: Graft.mainProfile) }
        return Shared.usagePool.terminalEntry
    }
}
