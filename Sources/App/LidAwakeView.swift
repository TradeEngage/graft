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
        VStack(spacing: 0) {
        PageHeader(title: L10n.text("Lid Awake"), icon: "laptopcomputer", id: "lid-awake")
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
                     Keeps the Mac running with the lid closed, and the screen on while the \
                     lid is open, so Claude and Claude Code sessions carry on. You don't need \
                     Caffeine or Amphetamine as well. Sleep with the lid closed is a system \
                     setting, so it asks for your password and stays as you leave it after \
                     Graft quits; quitting Graft asks first. The screen goes back to its usual \
                     sleep when Graft quits.
                     """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .formStyle(.grouped)
        }
        .onAppear { lid.refresh() }
    }
}
