import AppKit
import SwiftUI

/// The one page that matters: the main Claude account, the accounts connected
/// below it that lend it usage when it runs out, and separate Claudes that
/// keep their own window, chats and account.
struct AccountsPage: View {
    @EnvironmentObject private var store: ShortcutStore
    @EnvironmentObject private var usage: UsageMonitor
    @ObservedObject private var pool = Shared.usagePool
    @ObservedObject private var signIn = Shared.accountSignIn
    let showClaude: (UUID) -> Void
    let newClaude: () -> Void

    @State private var problem: String?
    @State private var showingCLI = false

    private var main: String { MainAccount.key }
    private var cliOnly: Bool { MainAccount.isCommandLineOnly }
    private var cli: String { UsagePoolController.commandLineKey }

    /// Connected accounts, in the order the relay turns to them.
    private var connected: [String] {
        let lenders = pool.lenders(of: main)
        let order = pool.order()
        return lenders.sorted { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
    }

    private var separate: [Shortcut] { store.shortcuts }

    var body: some View {
        VStack(spacing: 0) {
        PageHeader(title: L10n.text("Accounts"), icon: "person.2", id: "accounts")
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Until a secondary account is added, the page is the two-step setup.
                if connected.isEmpty && UsagePoolController.isSupported {
                    setupSection
                } else {
                    mainSection
                    connectedSection
                }
                separateSection
                // Only for someone who uses Claude Code in Terminal on another account.
                if !cliOnly && UsagePoolController.isSupported {
                    Button { showingCLI = true } label: {
                        Label("CLI Account…", systemImage: "terminal")
                    }
                    .identified("cli-account")
                }
            }
            .padding(20)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        }
        .onAppear { usage.refresh(store, prompting: .onceIfShut, freshness: .recent) }
        // Claude Code in a terminal draws on the same accounts, in the same order.
        .onChange(of: pool.lenders(of: main)) { lenders in
            guard !cliOnly, !pool.lenders(of: cli).isEmpty else { return }
            syncCommandLine(to: lenders)
        }
        .sheet(isPresented: $showingCLI) {
            CLIAccountSheet { showingCLI = false }
        }
        .alert(L10n.text("Something went wrong"), isPresented: .constant(problem != nil)) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: First-run setup

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Set up your accounts").font(.title2.weight(.semibold))
                Text("""
                     Graft keeps Claude Code working across your accounts: it uses your \
                     secondary accounts first and moves to the next one on its own.
                     """)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            setupStep(1, title: "Main account", done: MainAccount.entry() != nil) {
                Text(cliOnly ? "The account Claude Code is signed in to in Terminal. Everything starts here."
                             : "The account Claude Desktop is signed in to. Everything starts here.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(.tint)
                    Text(MainAccount.entry() == nil ? L10n.text("Not signed in yet") : MainAccount.name())
                        .font(.headline)
                    Spacer()
                    if !cliOnly {
                        Button("Open Claude") { open(profile: Graft.mainProfile, shortcut: nil) }
                    }
                }
                if MainAccount.entry() == nil {
                    Text(cliOnly ? "Run claude in Terminal and sign in with /login." : "Open Claude and sign in, then come back here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            setupStep(2, title: "Secondary accounts", done: false) {
                Text("""
                     Your other Claude accounts. Claude Code uses them first, so your main \
                     account keeps its room for Chat, and moves to the main account only \
                     when they are all at their limit. Add as many as you have; each signs \
                     in once in your browser.
                     """)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                setupButton
            }
        }
    }

    private func setupStep<Content: View>(_ number: Int, title: String, done: Bool,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Color.green : Color.accentColor).frame(width: 28, height: 28)
                if done {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.callout.weight(.bold)).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text(title)).font(.headline)
                content()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }

    @ViewBuilder
    private var setupButton: some View {
        switch signIn.phase {
        case .idle:
            Button { signIn.start(for: main, interactive: true) } label: {
                Label("Add Secondary Account…", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .identified("setup.add")
        default:
            connectButton
        }
    }

    // MARK: Main account

    private var mainSection: some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(MainAccount.name())
                        .font(.headline)
                    Text(cliOnly ? "The account Claude Code is signed in to in Terminal"
                                 : "The account Claude Desktop is signed in to")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !cliOnly {
                    Button("Open Claude") { open(profile: Graft.mainProfile, shortcut: nil) }
                        .identified("main.open")
                }
            }
            UsageSummary(entry: MainAccount.entry())
        } header: {
            Text("Main account")
        } footer: {
            Text(cliOnly ? "Sign in or switch with /login in Claude Code." : "Sign in or switch accounts inside Claude Desktop itself.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Connected accounts

    private var connectedSection: some View {
        Card {
            if !UsagePoolController.isSupported {
                Text("Connecting accounts needs macOS 15 or later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(connected.enumerated()), id: \.element) { index, key in
                    ConnectedRow(key: key, position: index + 1, count: connected.count,
                                 move: { move(key, by: $0) },
                                 remove: { disconnect(key) })
                }
                if connected.isEmpty {
                    Text("No secondary accounts yet")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .identified("connected.none")
                }
                connectButton
                LendingPausedNotice()
                if let problem = pool.problem {
                    Text(problem).font(.callout).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Secondary accounts")
        } footer: {
            Text("""
                 Your other Claude accounts. Claude Code (the Code tab in Claude, and \
                 the terminal if switched on) uses the first one with room, in this \
                 order, and the main account only once they are all at their limit. \
                 The Chat tab always uses the main account.
                 """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var connectButton: some View {
        switch signIn.phase {
        case .waiting:
            HStack {
                ProgressView().controlSize(.small)
                Text("Finish signing in in your browser…").font(.callout)
                Spacer()
                Button("Cancel") { signIn.cancel() }
            }
        case .failed(_, let message):
            HStack {
                Text(message).font(.callout).foregroundStyle(.red)
                Spacer()
                Button("OK") { signIn.dismissFailure() }
            }
        case .idle:
            Button {
                signIn.start(for: main, interactive: true)
            } label: {
                Label("Add Secondary Account…", systemImage: "plus.circle")
            }
            .identified("connected.add")
        }
    }

    private func syncCommandLine(to wanted: [String]) {
        for key in pool.lenders(of: cli) where !wanted.contains(key) { pool.removeLender(key, from: cli) }
        for key in wanted { pool.addLender(key, to: cli) }
    }

    private func move(_ key: String, by offset: Int) {
        var list = connected
        guard let index = list.firstIndex(of: key) else { return }
        let target = index + offset
        guard list.indices.contains(target) else { return }
        list.swapAt(index, target)
        pool.setOrder(list)
    }

    private func disconnect(_ key: String) {
        if key.hasPrefix(UsagePoolController.accountPrefix) {
            pool.remove(account: key)
        } else {
            pool.removeLender(key, from: main)
            pool.removeLender(key, from: cli)
        }
    }

    // MARK: Separate Claudes

    private var separateSection: some View {
        Card {
            ForEach(separate) { shortcut in
                Button { showClaude(shortcut.id) } label: {
                    HStack(spacing: 10) {
                        if let icon = FrontIcon.image(for: shortcut.iconPreset) {
                            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(shortcut.name).font(.headline)
                            Text(shortcut.installedName == nil ? L10n.text("Not created yet")
                                 : (pool.address(of: UsagePoolController.key(for: shortcut))
                                    ?? L10n.text("Own window, own chats")))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let figure = usage.entry(for: shortcut)?.currentUsage?.fiveHour {
                            Text("\(figure)%")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .identified("separate.\(shortcut.name)")
            }
            Button { newClaude() } label: {
                Label("New Separate Claude…", systemImage: "plus.square.on.square")
            }
            .identified("separate.add")
        } header: {
            Text("Separate Claudes")
        } footer: {
            Text("""
                 A separate Claude is its own Claude Desktop window, signed in to \
                 another account, with its own chats. It never lends or borrows usage.
                 """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func open(profile: URL, shortcut: Shortcut?) {
        ProfileOpener.open(profile: profile, shortcut: shortcut, among: store.shortcuts) { error in
            problem = error?.localizedDescription
        }
    }
}

/// One connected account: who it is, how much it has used, whether it can
/// lend right now, and its place in the order.
private struct ConnectedRow: View {
    let key: String
    let position: Int
    let count: Int
    let move: (Int) -> Void
    let remove: () -> Void
    @ObservedObject private var pool = Shared.usagePool
    @ObservedObject private var signIn = Shared.accountSignIn
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(position)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.accentColor, in: Circle())
                    .accessibilityLabel(L10n.format("Used %ld", position))
                VStack(alignment: .leading, spacing: 1) {
                    Text(pool.address(of: key) ?? pool.name(of: key)).font(.headline)
                    Text(pool.condition(of: key))
                        .font(.callout)
                        .foregroundStyle(pool.needsAttention(key) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
                Spacer()
                if pool.needsSignIn(key), key.hasPrefix(UsagePoolController.accountPrefix) {
                    Button("Sign In Again") {
                        signIn.renew(key, at: UsagePoolController.mainKey, interactive: true)
                    }
                }
                Button { move(-1) } label: { Image(systemName: "chevron.up") }
                    .disabled(position == 1)
                    .help("Use earlier")
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .disabled(position == count)
                    .help("Use later")
                Button { confirming = true } label: { Image(systemName: "minus.circle") }
                    .help("Disconnect")
            }
            .buttonStyle(.borderless)
            UsageSummary(entry: pool.entry(of: key))
        }
        .padding(.vertical, 2)
        .identified("connected.\(position)")
        .confirmationDialog(L10n.text("Disconnect this account?"), isPresented: $confirming) {
            Button("Disconnect", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Claude stops borrowing from it. Graft forgets its login here; to revoke it entirely, sign out of other sessions on claude.ai.")
        }
    }
}

struct LendingPausedNotice: View {
    @ObservedObject private var pool = Shared.usagePool

    var body: some View {
        if pool.lendingPaused {
            Button { pool.openKeychain(interactive: true) } label: {
                Label("Lending paused · open the keychain", systemImage: "lock")
                    .font(.callout)
            }
            .buttonStyle(.link)
            .help("Graft cannot read Claude's logins until macOS lets it into the keychain. macOS asks once; choose Always Allow.")
            .identified("lending-paused")
        }
    }
}

/// A titled group of rows on a plain background, in place of a grouped form,
/// which also draws in a window that is not on screen.
struct Card<Content: View, Header: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header.font(.headline)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
            footer
        }
    }
}

/// Claude Code in Terminal keeps its own login, which can be another account
/// than the Claude app's. Few people use it, so it lives behind a button
/// rather than on the page: who Terminal is signed in as, and whether it may
/// fall back on the secondary accounts.
struct CLIAccountSheet: View {
    @ObservedObject private var pool = Shared.usagePool
    let done: () -> Void

    private var main: String { MainAccount.key }
    private var cli: String { UsagePoolController.commandLineKey }
    private var hasSecondaries: Bool { !pool.lenders(of: main).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("CLI account").font(.title2.weight(.semibold))
                Text("""
                     For Claude Code in Terminal, the claude command. It has its own \
                     login, which can be a different account from the Claude app's.
                     """)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "terminal.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .identified("cli.account")
                if case .own = pool.terminalAccount {
                    UsageSummary(entry: pool.terminalEntry)
                }
                Toggle("Use my secondary accounts when it runs out", isOn: Binding(
                    get: { !pool.lenders(of: cli).isEmpty },
                    set: { on in share(on ? pool.lenders(of: main) : []) }))
                    .disabled(!hasSecondaries)
                    .help("Claude Code run outside Claude (a terminal, an editor) borrows from your secondary accounts, in the same order, when its own login runs out.")
                    .identified("connected.command-line")
                if !hasSecondaries {
                    Text("Add a secondary account first.").font(.callout).foregroundStyle(.secondary)
                }
                if let line = problemLine {
                    Text(line).font(.callout).foregroundStyle(.orange)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
            Text("Switch the account with /login in Claude Code.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var title: String {
        switch pool.terminalAccount {
        case .notSignedIn: return L10n.text("Not signed in")
        case .sameAsMain: return MainAccount.name()
        case .secondary(let key): return pool.address(of: key) ?? pool.name(of: key)
        case .own(let email): return email
        }
    }

    private var subtitle: String {
        switch pool.terminalAccount {
        case .notSignedIn: return L10n.text("Run claude in Terminal and sign in with /login.")
        case .sameAsMain: return L10n.text("Same account as the Claude app")
        case .secondary: return L10n.text("One of your secondary accounts")
        case .own: return L10n.text("A different account from the Claude app")
        }
    }

    private var problemLine: String? {
        guard !pool.lenders(of: cli).isEmpty else { return nil }
        switch pool.commandLineState {
        case .conflict(let name):
            return L10n.format("Not shared with Claude Code: its settings already set %@", name)
        case .unreadable:
            return L10n.text("Not shared with Claude Code: ~/.claude/settings.json could not be read")
        default:
            return nil
        }
    }

    private func share(_ wanted: [String]) {
        for key in pool.lenders(of: cli) where !wanted.contains(key) { pool.removeLender(key, from: cli) }
        for key in wanted { pool.addLender(key, to: cli) }
    }
}
