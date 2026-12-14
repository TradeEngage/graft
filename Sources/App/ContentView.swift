import AppKit
import SwiftUI

extension Notification.Name {
    /// Asks the main window for one of its pages, by its sidebar id.
    static let showPage = Notification.Name("ClaudeGraft.showPage")
}

/// The app's icon and name at the top of the sidebar.
struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("TradeEngage").font(.caption).foregroundStyle(.secondary)
                Text("Graft").font(.title3.weight(.semibold))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("TradeEngage Graft")
        .identified("sidebar.brand")
    }
}

struct ContentView: View {
    static let accountsID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
    static let lidAwakeID = UUID(uuidString: "00000000-0000-0000-0000-000000000007")!
    static let settingsID = UUID(uuidString: "00000000-0000-0000-0000-000000000008")!
    static let analyticsID = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    @EnvironmentObject private var store: ShortcutStore
    @State private var selection: UUID? = ContentView.accountsID
    @State private var pendingDeletion: UUID?
    @State private var pendingDeletionIsOpen = false
    @State private var problem: String?
    @State private var problemTitle = L10n.text("The Claude was deleted")

    private let tokens: TokenUsageCenter?

    init(selection: UUID? = ContentView.accountsID, tokens: TokenUsageCenter? = nil) {
        _selection = State(initialValue: selection)
        self.tokens = tokens
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { selection }, set: { if let chosen = $0 { selection = chosen } })) {
                page("Accounts", icon: "person.2", tag: Self.accountsID)
                page("Analytics", icon: "chart.bar", tag: Self.analyticsID)
                page("Lid Awake", icon: "laptopcomputer", tag: Self.lidAwakeID)
                page("Settings", icon: "gearshape", tag: Self.settingsID)
                if !store.shortcuts.isEmpty {
                    Section("Separate Claudes") {
                        ForEach(store.shortcuts) { shortcut in
                            Label {
                                Text(shortcut.name)
                            } icon: {
                                if let icon = FrontIcon.image(for: shortcut.iconPreset) {
                                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: "app")
                                }
                            }
                            .tag(shortcut.id)
                            .contextMenu {
                                Button(L10n.text(store.isDraft(shortcut) ? "Discard" : "Delete…"), role: .destructive) {
                                    requestDeletion(of: shortcut.id)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) { SidebarBrand() }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                UpdateRecoveryNotice()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .untitledWindow()
        }
        .navigationSplitViewStyle(.balanced)
        .confirmationDialog(deletionTitle,
                            isPresented: Binding(get: { pendingDeletion != nil },
                                                 set: { if !$0 { pendingDeletion = nil } }),
                            titleVisibility: .visible) {
            Button("Delete App Only") { delete(alsoProfile: false) }
            if !pendingDeletionIsOpen {
                Button("Delete App and Profile", role: .destructive) { delete(alsoProfile: true) }
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text(deletionMessage)
        }
        .alert(problemTitle, isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showPage)) { note in
            if let page = note.object as? UUID { selection = page }
        }
        .environment(\.controlSurface, ControlSurface.window)
    }

    @ViewBuilder
    private var detail: some View {
        if selection == Self.settingsID {
            SettingsView(asPage: true)
        } else if selection == Self.analyticsID {
            TokenUsageView(center: tokens ?? Shared.tokenUsage)
        } else if selection == Self.lidAwakeID {
            LidAwakeView()
        } else if let selection, let index = store.shortcuts.firstIndex(where: { $0.id == selection }) {
            ShortcutDetail(shortcut: $store.shortcuts[index], requestDelete: { requestDeletion(of: selection) })
                .id(selection)
        } else {
            AccountsPage(showClaude: { selection = $0 }, newClaude: add)
        }
    }

    private func page(_ title: String, icon: String, tag: UUID) -> some View {
        Label(L10n.text(title), systemImage: icon).tag(tag).identified("sidebar.\(title.lowercased())")
    }

    /// A separate Claude always keeps its own chats and never shares usage.
    private func add() {
        var shortcut = Shortcut(name: store.uniqueName(), source: .own)
        shortcut.iconPreset = Shortcut.IconPreset.next(besides: Shared.usagePool.coloursInUse)
        store.shortcuts.append(shortcut)
        selection = shortcut.id
    }

    /// One that was never created holds nothing, so it just goes.
    private func requestDeletion(of id: UUID) {
        guard let shortcut = store.shortcut(id) else { return }
        if store.isDraft(shortcut) {
            if selection == id { selection = Self.accountsID }
            store.shortcuts.removeAll { $0.id == id }
            return
        }
        pendingDeletionIsOpen = Graft.isRunning(profile: shortcut.profileDir)
        pendingDeletion = id
    }

    private func delete(alsoProfile: Bool) {
        guard let pendingDeletion, let shortcut = store.shortcut(pendingDeletion) else { return }
        self.pendingDeletion = nil
        if let refusal = store.deletionRefusal(of: shortcut, deletingProfile: alsoProfile,
                                               isOpen: alsoProfile && Graft.isRunning(profile: shortcut.profileDir)) {
            problemTitle = L10n.text("Nothing was deleted")
            problem = refusal
            return
        }
        let message = store.delete(pendingDeletion, deletingProfile: alsoProfile)
        guard store.shortcut(pendingDeletion) == nil else {
            problemTitle = L10n.text("Nothing was deleted")
            problem = message
            return
        }
        if selection == pendingDeletion { selection = Self.accountsID }
        problemTitle = L10n.text("The Claude was deleted")
        problem = message
    }

    private var deletionMessage: String {
        guard let pendingDeletion, let shortcut = store.shortcut(pendingDeletion) else { return "" }
        return L10n.format("""
            The app is removed from %@ either way.

            Its profile folder, %@, holds that account's login and chat history. \
            Deleting it cannot be undone.
            """, Installer.installDirectory.path, shortcut.folder)
            + (pendingDeletionIsOpen
               ? "\n\n" + L10n.format("“%@” is open, so its profile cannot be deleted now. Quit it first to delete the profile too.",
                                      shortcut.name)
               : "")
    }

    private var deletionTitle: String {
        guard let pendingDeletion, let shortcut = store.shortcut(pendingDeletion) else {
            return L10n.text("Delete this Claude?")
        }
        return L10n.format("Delete “%@”?", shortcut.name)
    }
}
