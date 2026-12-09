import AppKit
import SwiftUI

/// What clicking the menu bar item opens: the combined five-hour room, each
/// account in the order it is used, Lid Awake, and the way into the app.
struct MenuBarContent: View {
    @EnvironmentObject private var store: ShortcutStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var usage: UsageMonitor
    @ObservedObject private var pool = Shared.usagePool
    @ObservedObject private var updater = Shared.updater
    let openMainWindow: () -> Void

    var body: some View {
        let members = CombinedRoom.members()
        let room = CombinedRoom.combine(members.map { $0.entry?.currentUsage?.fiveHour })
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("5-hour limit, all accounts")
                        .font(.headline)
                    Spacer()
                    Text(room.map { "\($0.used)%" } ?? "–")
                        .font(.title3.monospacedDigit().weight(.semibold))
                }
                UsageMeterBar(percent: room?.used ?? 0)
            }
            .identified("combined")

            Divider()

            ForEach(Array(members.enumerated()), id: \.element.key) { index, member in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(index == 0 ? L10n.text("Main") : "\(index)")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                        Text(member.name).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        if index == 0 {
                            Button { usage.refresh(store, interactive: true) } label: {
                                Image(systemName: "arrow.clockwise")
                                    .rotationEffect(.degrees(usage.isRefreshing ? 180 : 0))
                            }
                            .buttonStyle(.borderless)
                            .disabled(usage.isRefreshing)
                            .help("Refresh usage")
                            .accessibilityLabel(L10n.text("Refresh usage"))
                            .identified("refresh-usage")
                        }
                    }
                    if let entry = member.entry {
                        UsageMeters(entry: entry)
                    } else {
                        Text("No usage reported yet").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                .identified("account.\(index)")
            }

            AddAccountButton()

            Divider()

            LidAwakeToggle().toggleStyle(.checkbox)
            LendingPausedNotice()

            if let version = updater.availableVersion {
                Button { updater.install() } label: {
                    Label(L10n.format("Install TradeEngage Graft %@", version), systemImage: "arrow.down.circle")
                }
                .buttonStyle(.link)
                .identified("graft-update")
            }

            VStack(spacing: 10) {
                Button { show(ContentView.accountsID) } label: {
                    Text("Open TradeEngage Graft").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .identified("open-window")
                HStack {
                    link("Accounts", icon: "person.2", page: ContentView.accountsID)
                    Spacer()
                    link("Analytics", icon: "chart.bar", page: ContentView.analyticsID)
                    Spacer()
                    link("Settings", icon: "gearshape", page: ContentView.settingsID)
                    Spacer()
                    Button { AppDelegate.quit() } label: {
                        Label("Quit", systemImage: "power")
                    }
                    .buttonStyle(.borderless)
                    .identified("quit")
                }
                .font(.callout)
            }
        }
        .padding(16)
        .frame(width: 330)
        .onAppear { Shared.lidAwake.refresh() }
        .environment(\.controlSurface, ControlSurface.dropdown)
    }

    private func link(_ title: String, icon: String, page: UUID) -> some View {
        Button { show(page) } label: { Label(L10n.text(title), systemImage: icon) }
            .buttonStyle(.borderless)
            .identified("link.\(title.lowercased())")
    }

    /// Opens the window, then the page; a window opened afresh builds its view first.
    private func show(_ page: UUID) {
        openMainWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: .showPage, object: page)
        }
    }
}

/// One plain bar, for the combined figure.
struct UsageMeterBar: View {
    let percent: Int

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(UsageBar.tint(percent))
                    .frame(width: max(2, geometry.size.width * min(max(Double(percent) / 100, 0), 1)))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// A row that reads like a menu item rather than a button.
struct MenuButton: View {
    let title: String
    /// Asked for apart from the title, which changes while the action runs.
    let id: String
    let icon: String?
    let iconTint: Color?
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, id: String, icon: String? = nil, iconTint: Color? = nil,
         action: @escaping () -> Void) {
        self.title = L10n.text(title)
        self.id = id
        self.icon = icon
        self.iconTint = iconTint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .foregroundStyle(iconTint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
                }
                Text(title)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(hovering ? Color.accentColor.opacity(0.15) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .identified(id)
    }
}

/// An account's windows as the dropdown draws them, three abreast and always
/// in thirds, so a week stands under the week above it whether or not the
/// account has the other two.
struct UsageMeters: View {
    let entry: UsageMonitor.Entry

    var body: some View {
        if let usage = entry.usage {
            if usage.fiveHour == nil {
                NoFiveHourLimit(font: .subheadline, dimmed: entry.isDimmed)
            }
            HStack(alignment: .top, spacing: 18) {
                if let fiveHour = usage.fiveHour {
                    UsageMeter(label: "5 hours", percent: fiveHour, resets: usage.fiveHourReset,
                               dimmed: entry.isDimmed)
                        .identified("five-hour")
                }
                UsageMeter(label: "Week", percent: usage.week, resets: usage.weekReset, dimmed: entry.isDimmed)
                    .identified("week")
                if let fable = usage.fable {
                    UsageMeter(label: "Fable", percent: fable, resets: usage.fableReset, dimmed: entry.isDimmed)
                        .identified("fable")
                }
                let shown = 1 + (usage.fiveHour == nil ? 0 : 1) + (usage.fable == nil ? 0 : 1)
                ForEach(shown..<3, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity).frame(height: 0).accessibilityHidden(true)
                }
            }
        } else {
            Text("No usage reported yet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .identified("no-usage")
        }
    }
}

/// One window as a third of an account's row: what it is and how much is
/// spent over the bar, when it resets under it.
struct UsageMeter: View {
    let label: String
    let percent: Int
    var resets: Date?
    var dimmed = false

    private var fraction: Double { min(max(Double(percent) / 100, 0), 1) }

    var body: some View {
        // On a clock of its own, as `UsageBar` is and for its reason.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let remaining = resets.flatMap { Graft.countdown(to: $0, from: context.date) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(L10n.text(label))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(percent)%")
                        .font(.body.monospacedDigit().weight(.medium))
                        .foregroundStyle(percent < 70 ? AnyShapeStyle(.primary) : AnyShapeStyle(UsageBar.tint(percent)))
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.2))
                        Capsule()
                            .fill(UsageBar.tint(percent))
                            .frame(width: max(2, geometry.size.width * fraction))
                    }
                }
                .frame(height: 6)
                Text(remaining.map { L10n.format("Resets in %@", $0) } ?? " ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .help(remaining.map { L10n.format("Resets in %@", $0) } ?? "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityRepresentation {
                ProgressView(value: fraction) { Text(L10n.text(label)) }
            }
            .accessibilityValue(remaining.map {
                L10n.format("%1$ld%% used, resets in %2$@", percent, $0)
            } ?? L10n.format("%ld%% used", percent))
        }
        .opacity(dimmed ? 0.45 : 1)
    }
}

/// Where the five-hour bar would be, on an account that has no such window.
/// A bar at 0% reads as a window with nothing spent in it yet, which is not
/// the same thing, and it never moved however hard the account was used.
struct NoFiveHourLimit: View {
    let font: Font
    var dimmed = false

    var body: some View {
        Text("No 5-hour limit on this account")
            .font(font)
            .foregroundStyle(.secondary)
            .opacity(dimmed ? 0.45 : 1)
            .identified("no-five-hour-limit")
    }
}

struct UsageBar: View {
    let label: String
    let percent: Int
    var resets: Date?
    var dimmed = false
    /// The countdown beside the figure rather than under it, as the window
    /// draws it: three bars with a line each under them were what pushed a
    /// Claude's pane past the bottom of the smallest window.
    var inline = false
    /// Holds the line under the bar while no reset is known, for what is
    /// laid over its far end.
    var keepsLine = false

    private var fraction: Double { min(max(Double(percent) / 100, 0), 1) }

    private var tint: Color { Self.tint(percent) }

    static func tint(_ percent: Int) -> Color {
        switch percent {
        case ..<70: return .green
        case ..<90: return .orange
        default: return .red
        }
    }

    private func countdown(_ remaining: String?) -> some View {
        Text(remaining ?? "")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .frame(width: 76, alignment: .trailing)
            .help(remaining.map { L10n.format("Resets in %@", $0) } ?? "")
    }

    var body: some View {
        // On a clock of its own because SwiftUI only redraws a bar whose
        // inputs changed. A Fable bar whose figures stayed put sat at one
        // countdown for ten minutes beside a weekly one that kept counting,
        // and a window drawn earlier disagreed with the dropdown by two. The
        // whole bar rather than the line under it, so that what VoiceOver
        // reads counts down with what is on screen.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let remaining = resets.flatMap { Graft.countdown(to: $0, from: context.date) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L10n.text(label))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            Capsule()
                                .fill(tint)
                                .frame(width: max(2, geometry.size.width * fraction))
                        }
                    }
                    .frame(height: 5)
                    Text("\(percent)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                    if inline { countdown(remaining) }
                }
                if let remaining, !inline {
                    Text("Resets in \(remaining)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 60)
                } else if keepsLine, !inline {
                    Text(verbatim: " ").font(.caption2.monospacedDigit())
                }
            }
            // One progress indicator, where it was three bits of text and a
            // shape: the figure read out with no word of what it was a figure
            // of. The sentence is the value's description, which is what
            // VoiceOver says in place of the bare fraction a bar carries.
            .accessibilityRepresentation {
                ProgressView(value: fraction) { Text(L10n.text(label)) }
            }
            .accessibilityValue(remaining.map {
                L10n.format("%1$ld%% used, resets in %2$@", percent, $0)
            } ?? L10n.format("%ld%% used", percent))
        }
        .opacity(dimmed ? 0.45 : 1)
    }
}

/// When an account's figures were taken, where from, and a way to ask again.
///
/// Said under every account rather than only once a figure has gone stale:
/// a bar that is quietly five minutes behind looks exactly like one that is
/// current, and a figure read off the profile's own record when the service
/// would not answer looks exactly like a live one.
struct UsageFreshness: View {
    let entry: UsageMonitor.Entry
    let refresh: () -> Void
    @ObservedObject private var monitor = Shared.usage

    private var spinning: Bool {
        monitor.isRefreshing && (monitor.refreshingProfile == nil || monitor.refreshingProfile == entry.id)
    }

    var body: some View {
        // Time and reason share a line: under each other they were the line
        // that pushed the main window past its height.
        HStack(spacing: 4) {
                // Ticks on its own, so "2 min ago" does not sit there for an
                // hour between passes that changed nothing.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(entry.freshness(now: context.date))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .identified("freshness")
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if let note = entry.note {
                    Text("·").font(.caption2).foregroundStyle(.tertiary)
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(note)
                        .identified("usage-note")
                }
                Spacer(minLength: 4)
                Button(action: refresh) {
                    if spinning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(spinning)
                .help("Ask Anthropic for this account's usage now")
                .accessibilityLabel(L10n.format("Refresh usage for %@", entry.name))
                .identified("refresh-usage")
        }
    }

}

/// Connects another account from the menu: the browser opens on claude.ai,
/// and the account joins the list once signed in.
struct AddAccountButton: View {
    @ObservedObject private var signIn = Shared.accountSignIn

    var body: some View {
        switch signIn.phase {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Finish signing in in your browser…").font(.callout)
                Spacer()
                Button("Cancel") { signIn.cancel() }.buttonStyle(.borderless)
            }
        case .failed(_, let message):
            HStack {
                Text(message).font(.callout).foregroundStyle(.red).lineLimit(2)
                Spacer()
                Button("OK") { signIn.dismissFailure() }.buttonStyle(.borderless)
            }
        case .idle:
            Button { signIn.start(for: MainAccount.key, interactive: true) } label: {
                Label("Add Account…", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderless)
            .disabled(!UsagePoolController.isSupported)
            .identified("add-account")
        }
    }
}
