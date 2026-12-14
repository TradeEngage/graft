import AppKit
import Combine
import IOKit.pwr_mgt
import SwiftUI

/// Keeps the Mac running with the lid closed, through `pmset -a disablesleep`.
/// The setting is the system's, not Graft's: it outlives Graft, so it is read
/// back from `pmset` every time rather than remembered here.
///
/// That setting stops the system sleeping but lets the display sleep, and
/// the screen lock with it, when the lid is open and nobody touches the Mac.
/// So while it is on, Graft also holds the assertion Caffeine and
/// `caffeinate -d` hold, which keeps the display on. The assertion is Graft's
/// own: it goes when the switch goes off or Graft quits.
final class LidAwake: ObservableObject {
    @Published private(set) var isOn = false {
        didSet { if isOn != oldValue { holdDisplay(isOn) } }
    }
    @Published private(set) var onBattery = false
    /// "On battery, 72%" or "Plugged in, 95%".
    @Published private(set) var power = ""
    @Published private(set) var problem: String?

    private let queue = DispatchQueue(label: "graft.lid-awake")
    private var timer: Timer?

    func start() {
        refresh()
        // Something else may change it (pmset in a terminal, another app).
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        queue.async {
            let awake = Self.sleepDisabled()
            let power = Self.powerSummary()
            DispatchQueue.main.async {
                if self.isOn != awake { self.isOn = awake }
                if self.onBattery != power.onBattery { self.onBattery = power.onBattery }
                if self.power != power.text { self.power = power.text }
            }
        }
    }

    /// Asks for an administrator password, since `pmset -a` changes a
    /// system-wide setting. Returns false when the prompt is cancelled.
    @discardableResult
    func set(_ awake: Bool) -> Bool {
        // The only value interpolated is a literal 0 or 1.
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(awake ? 1 : 0)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        let cancelled = (error?[NSAppleScript.errorNumber] as? Int) == -128
        problem = error == nil || cancelled ? nil : L10n.text("macOS refused to change the sleep setting.")
        isOn = Self.sleepDisabled()
        refresh()
        return error == nil
    }

    func toggle() { set(!isOn) }

    private var displayAssertion: IOPMAssertionID?

    private func holdDisplay(_ hold: Bool) {
        if hold, displayAssertion == nil {
            var id = IOPMAssertionID(0)
            let made = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                   IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                   "TradeEngage Graft keeps the Mac awake" as CFString, &id)
            if made == kIOReturnSuccess { displayAssertion = id }
        } else if !hold, let id = displayAssertion {
            IOPMAssertionRelease(id)
            displayAssertion = nil
        }
    }

    /// What the detail line under the switch says.
    var detail: String {
        guard isOn else { return L10n.text("Closing the lid or leaving the Mac idle puts it to sleep.") }
        return onBattery
            ? L10n.format("%@. Plug in for long runs.", power)
            : L10n.format("%@. Sessions keep running.", power)
    }

    /// Asked when Graft quits with sleep still off. False cancels the quit.
    func mayQuit() -> Bool {
        guard Self.sleepDisabled() else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.text("Your Mac still stays awake with the lid closed.")
        alert.informativeText = L10n.text("Quitting TradeEngage Graft does not change this. Turn normal sleep back on first?")
        alert.addButton(withTitle: L10n.text("Restore Sleep and Quit"))
        alert.addButton(withTitle: L10n.text("Keep Awake and Quit"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return set(false)
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    private static func run(_ path: String, _ arguments: [String]) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func sleepDisabled() -> Bool {
        isSleepDisabled(pmset: run("/usr/bin/pmset", ["-g"]))
    }

    static func isSleepDisabled(pmset output: String) -> Bool {
        output.split(separator: "\n").contains { line in
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return parts.count == 2 && parts[0] == "SleepDisabled" && parts[1] == "1"
        }
    }

    static func powerSummary() -> (onBattery: Bool, text: String) {
        powerSummary(batt: run("/usr/bin/pmset", ["-g", "batt"]))
    }

    static func powerSummary(batt output: String) -> (onBattery: Bool, text: String) {
        let onBattery = output.contains("'Battery Power'")
        let percent = output.range(of: #"\d+%"#, options: .regularExpression).map { String(output[$0]) }
        let source = L10n.text(onBattery ? "On battery" : "Plugged in")
        return (onBattery, percent.map { "\(source), \($0)" } ?? source)
    }

    /// A laptop outline with a bolt on its screen when it stays awake, and
    /// "zzz" when it sleeps normally. A template, so it follows the menu bar.
    static func icon(awake: Bool, height: CGFloat = 16) -> NSImage {
        let size = NSSize(width: height * 1.4, height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            let line = height * 0.09
            let baseHeight = height * 0.11
            let screen = NSRect(x: rect.width * 0.14, y: baseHeight + line * 1.2,
                                width: rect.width * 0.72, height: rect.height - baseHeight - line * 1.8)
            let frame = NSBezierPath(roundedRect: screen, xRadius: line * 1.2, yRadius: line * 1.2)
            frame.lineWidth = line
            NSColor.black.setStroke()
            frame.stroke()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: rect.width, height: baseHeight),
                         xRadius: baseHeight / 2, yRadius: baseHeight / 2).fill()
            if let glyph = NSImage(systemSymbolName: awake ? "bolt.fill" : "zzz", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: screen.height * 0.62, weight: .bold)) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: screen.midX - g.width / 2, y: screen.midY - g.height / 2,
                                      width: g.width, height: g.height))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
