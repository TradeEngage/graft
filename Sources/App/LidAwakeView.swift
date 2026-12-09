import AppKit
import Combine
import SwiftUI

/// The switch, as the dropdown and the Lid Awake page both show it.
struct LidAwakeToggle: View {
    @ObservedObject var lid = Shared.lidAwake

    var body: some View {
        Toggle("Stay Awake with Lid Closed", isOn: Binding(get: { lid.isOn }, set: { lid.set($0) }))
            .help(lid.detail)
            .identified("lid-awake")
    }
}

/// The sidebar page: the switch, what it is doing now, and what it costs.
struct LidAwakeView: View {
    @ObservedObject private var lid = Shared.lidAwake

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: LidAwake.icon(awake: lid.isOn, height: 22))
                        .foregroundStyle(lid.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lid.isOn ? "Stays awake with lid closed" : "Normal sleep")
                            .font(.headline)
                        Text(lid.detail)
                            .font(.callout)
                            .foregroundStyle(lid.isOn && lid.onBattery ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                }
                .identified("lid-awake.state")
                LidAwakeToggle()
                if let problem = lid.problem {
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
            } footer: {
                Text("""
                     Keeps the Mac running with the lid closed, so Claude and Claude Code \
                     sessions carry on. It is a system setting, so it asks for your password \
                     and stays as you leave it after Graft quits. Quitting Graft asks first.
                     """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .formStyle(.grouped)
        .navigationSubtitle(L10n.text("Lid Awake"))
        .onAppear { lid.refresh() }
    }
}

/// A second menu bar item, there only while the lid keeps the Mac awake, so
/// the setting cannot be forgotten once Graft's window is put away.
@MainActor
final class LidAwakeStatusItem: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?
    private var watch: AnyCancellable?
    private let detailItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func start(_ lid: LidAwake = Shared.lidAwake) {
        watch = lid.$isOn.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] on in
            on ? self?.show() : self?.hide()
        }
    }

    private func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = LidAwake.icon(awake: true)
        item.button?.toolTip = L10n.text("Lid Awake: stays awake with the lid closed")
        item.button?.setAccessibilityLabel(L10n.text("Lid Awake"))
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let header = NSMenuItem(title: L10n.text("Stays awake with lid closed"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        detailItem.isEnabled = false
        let allow = NSMenuItem(title: L10n.text("Allow Sleep (Lid Closed Sleeps)"), action: #selector(allowSleep), keyEquivalent: "")
        allow.target = self
        menu.items = [header, detailItem, .separator(), allow]
        item.menu = menu
        self.item = item
    }

    private func hide() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }

    nonisolated func menuWillOpen(_ menu: NSMenu) {
        Task { @MainActor in
            Shared.lidAwake.refresh()
            detailItem.title = Shared.lidAwake.detail
        }
    }

    @objc private func allowSleep() {
        Shared.lidAwake.set(false)
    }
}
