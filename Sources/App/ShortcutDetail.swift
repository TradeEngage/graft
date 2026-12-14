import AppKit
import Combine
import SwiftUI

struct ShortcutDetail: View {
    @EnvironmentObject private var store: ShortcutStore
    /// The figures come from here rather than from this profile's own history
    /// file, so the window and the menu bar cannot disagree about one account.
    @EnvironmentObject private var usage: UsageMonitor
    @Binding var shortcut: Shortcut
    let requestDelete: () -> Void

    @State private var error: String?
    @State private var errorTitle = L10n.text("Something went wrong")

    /// Looked up off the main thread and refreshed on a timer. Reading them
    /// during a view update would mean touching the filesystem and running
    /// pgrep inside the body, and blocking there re-enters AppKit layout.
    @State private var installedAt: URL?
    @State private var isRunning = false
    @State private var profileExists = false
    @State private var installing = false
    @State private var iconPreviews: [Shortcut.IconPreset: NSImage] = [:]

    /// Set once the folder is typed by hand, so renaming stops rewriting it.
    ///
    /// Only the folder field sets it, and the page as it opens. An `onChange`
    /// of the folder also saw the folder the name had just chosen, so the
    /// folder followed the first keystroke and no other: backspacing
    /// "Claude 2" left it on Claude-Profile, the folder an empty name gives.
    @State private var folderIsCustom = false
    /// A created shortcut's folder as typed, kept here until Update applies
    /// it. Written straight into the list, every keystroke was a profile
    /// change the next start carried into the bundle, so leaving the page
    /// without pressing Update re-pointed the shortcut at an empty profile.
    @State private var folderDraft: String?
    @State private var choosingIcon = false

    private let clock = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    private var claudeMissing: Bool {
        !FileManager.default.fileExists(atPath: Graft.claudeApp.path)
    }


    var body: some View {
        Form {
            // Held still while Create or Update runs: what it is writing was
            // read from these fields as the button was pressed.
            identitySection
                .disabled(installing)

            Section {
                UsageSummary(entry: plan)
            } header: {
                UsageSummary.header(for: plan) {
                    usage.refresh(store, interactive: true, focus: shortcut.profileDir)
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .safeAreaInset(edge: .top, spacing: 0) {
            PageHeader(title: shortcut.name.isEmpty ? L10n.text("Separate Claude") : shortcut.name,
                       image: FrontIcon.image(for: shortcut.iconPreset), subtitle: status, id: "claude")
                .background(.background)
        }
        .onAppear {
            // A folder other than the one the name gives was typed by hand on
            // an earlier visit, and renaming keeps it. One another shortcut
            // has is not kept: the next key gives it a folder of its own.
            // A number after the name's folder is one the name chose too, and
            // stays the name's when the folder that forced it is gone. One on
            // disk holds a login, so it was adopted by hand and is kept.
            let given = Shortcut.folderName(for: shortcut.name)
            let numbered = shortcut.folder.hasPrefix(given + "-")
                && Int(shortcut.folder.dropFirst(given.count + 1)) != nil
                && !Graft.exists(shortcut.profileDir)
            folderIsCustom = !isCreated && folderHolder == nil && !numbered
                && shortcut.folder != store.suggestedFolder(for: shortcut.name, of: shortcut.id)
            refresh()
            loadIconPreviews()
            // Selecting a profile is someone looking at its figures, which is the
            // rung below a press: current within the minute, and allowed to ask
            // for keychain access once if that is what stands in the way.
            usage.refresh(store, prompting: .onceIfShut, freshness: .recent)
        }
        .onReceive(clock) { _ in refresh() }
        .alert(errorTitle, isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .controls(profile: shortcut.profileDir)
    }

    /// What the shortcut is and where its chats come from.
    private var identitySection: some View {
        Section {
            // Icon, name and folder share one row: the three say what the
            // shortcut is, and stacked they pushed everything else below
            // the bottom of the window. Whether it is created and running
            // is the window's subtitle.
            HStack(spacing: 10) {
                iconButton
                TextField("Name", text: $shortcut.name)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .onChange(of: shortcut.name) { _ in
                        // Never once created: its app opens the folder it was
                        // made with. `installedName` is in the list from the
                        // start, where `installedAt` arrives after the page
                        // opens, and a name typed before it did moved a
                        // created shortcut's folder.
                        guard !isCreated, !folderIsCustom else { return }
                        shortcut.folder = store.suggestedFolder(for: shortcut.name, of: shortcut.id)
                    }
                    .identified("name")
                // The field carries no title of its own, so without this
                // VoiceOver reads only whatever has been typed.
                // Its label hidden as the name's is: an empty one still had
                // room kept for it, which dropped the box below the name's
                // or took 20 points off its width.
                TextField("", text: folderField)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.body.monospaced())
                    .frame(width: Self.folderBoxWidth(for: shortcut.folder))
                    .help("Profile folder")
                    .accessibilityLabel(L10n.text("Profile folder"))
                    .identified("folder")
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([shortcut.profileDir])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                // SwiftUI reads the folder symbol out as "Move".
                .accessibilityLabel(L10n.text("Show in Finder"))
                .identified("show-in-finder")
                InfoButton(Self.shortcutNote, about: "Shortcut", id: "shortcut-info")
            }
            // Said before Create is pressed, which refuses it.
            if let holder = folderHolder {
                let note = L10n.format("“%@” already uses the folder %@. Give this shortcut a folder of its own.",
                                       holder.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       pendingFolder)
                OneLineNote(text: note, more: note, topic: "Profile folder", attention: true,
                            id: "folder-taken-note")
            }
        }
    }

    /// Wide enough to show the whole folder: at a fixed 130 points the -2 that
    /// sets a new Claude's folder apart from another's was the part cut off.
    static func folderBoxWidth(for folder: String) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let text = (folder as NSString).size(withAttributes: [.font: font]).width
        return min(max(130, ceil(text) + 18), 260)
    }

    /// Delete on the left, what the shortcut is for on the right.
    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button(L10n.text(isDraft ? "Discard" : "Delete…"),
                   role: .destructive, action: requestDelete)
                .disabled(installing)
                .identified("delete")
            Spacer()
            Button("Open", action: open)
                .disabled(installedAt == nil || installing)
                .identified("open")
            Button(action: install) {
                // The button keeps its width, so nothing beside it moves
                // while the spinner stands in for its title.
                Text(installTitle)
                    .opacity(installing ? 0 : 1)
                    .overlay { if installing { ProgressView().controlSize(.small) } }
            }
                .keyboardShortcut(.defaultAction)
                .disabled(shortcut.name.trimmingCharacters(in: .whitespaces).isEmpty || claudeMissing
                          || installing)
                // Named apart from its text, which the spinner hides while
                // the shortcut is being written.
                .accessibilityLabel(installTitle)
                // Where it was put, which the status line used to carry.
                .help(installedAt?.path ?? "")
                .identified("install")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var installTitle: String {
        L10n.text(installedAt == nil ? "Create" : "Update")
    }

    /// Created or not, and running or not, in one line; where the shortcut
    /// was put is on its tooltip. A missing Claude is said here rather than
    /// in a section of its own: that section was the 46 points that made the
    /// fullest page scroll on a Mac without Claude, and nothing can be running
    /// without it anyway.
    private var status: String {
        [L10n.text(installedAt == nil ? "Not created yet" : "Created"),
         L10n.text(claudeMissing ? "Claude.app was not found." : isRunning ? "Running" : "Not running")]
            .joined(separator: " · ")
    }

    /// The icon in use, opening the rest only when asked: twelve of them laid
    /// out in the window took more room than every other setting together.
    private var iconButton: some View {
        Button { choosingIcon.toggle() } label: {
            iconImage(shortcut.iconPreset).frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Shortcut icon")
        .accessibilityLabel(L10n.text("Shortcut icon"))
        .accessibilityValue(Text(shortcut.iconPreset.title))
        .identified("icon")
        .popover(isPresented: $choosingIcon, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(46), spacing: 6), count: 6),
                          spacing: 6) {
                    ForEach(Shortcut.IconPreset.allCases) { preset in
                        Button {
                            shortcut.iconPreset = preset
                            choosingIcon = false
                        } label: {
                            iconImage(preset)
                                .frame(width: 38, height: 38)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 8)
                                    .fill(preset == shortcut.iconPreset
                                          ? Color.accentColor.opacity(0.12) : .clear))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .stroke(preset == shortcut.iconPreset
                                            ? Color.accentColor : Color.secondary.opacity(0.2),
                                            lineWidth: preset == shortcut.iconPreset ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(preset.title)
                        .accessibilityLabel(Text(preset.title))
                        .accessibilityValue(Text(preset == shortcut.iconPreset
                                                 ? L10n.text("Selected") : ""))
                        .identified("icon.\(preset.rawValue)")
                    }
                }
                Text("Used in Finder and the Dock; a running Claude shows its own.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func iconImage(_ preset: Shortcut.IconPreset) -> some View {
        if let image = iconPreviews[preset] {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "app.dashed").resizable().scaledToFit().padding(4)
        }
    }

    private static let shortcutNote = L10n.text("""
            The name is what the installed shortcut app is called. The profile folder is where \
            this account's login, chats and settings are kept, inside \
            ~/Library/Application Support.

            Naming an existing folder adopts that profile instead of starting an \
            empty one.
            """)

    private func loadIconPreviews() {
        guard iconPreviews.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let previews = Dictionary(uniqueKeysWithValues:
                Shortcut.IconPreset.allCases.compactMap { preset in
                    Installer.previewIcon(for: preset).map { (preset, $0) }
                })
            DispatchQueue.main.async { iconPreviews = previews }
        }
    }

    /// This shortcut's own figures, never those of another on the same folder.
    private var plan: UsageMonitor.Entry? { usage.entry(for: shortcut) }

    /// The folder Create or Update would write, as typed.
    private var pendingFolder: String {
        (folderDraft ?? shortcut.folder).trimmingCharacters(in: .whitespaces)
    }

    /// Another shortcut on the folder this one would be created in or moved
    /// to, which Create and Update refuse. A created one staying where it is
    /// has nothing pending.
    private var folderHolder: Shortcut? {
        let folder = pendingFolder
        guard !isCreated || !Graft.isNamed(folder, shortcut.folder) else { return nil }
        return store.shortcuts.first { $0.id != shortcut.id && Graft.isNamed($0.folder, folder) }
    }

    /// As `ShortcutStore.isDraft` has it: a folder another shortcut has is
    /// that one's data, so leaving it behind is Discard, not Delete.
    private var isDraft: Bool {
        installedAt == nil && shortcut.installedName == nil && (!profileExists || folderHolder != nil)
    }

    private var isCreated: Bool { shortcut.installedName != nil || installedAt != nil }

    /// Straight into the list until the shortcut is created, since nothing
    /// runs it yet and the name goes on suggesting a folder; held back after.
    private var folderField: Binding<String> {
        Binding(get: { folderDraft ?? shortcut.folder },
                set: { typed in
                    if isCreated {
                        folderDraft = typed
                    } else if typed != shortcut.folder {
                        folderIsCustom = true
                        shortcut.folder = typed
                    }
                })
    }

    /// The list takes the name and folder only once the app carries them, so
    /// a refused Update leaves it describing the shortcut that still runs.
    ///
    /// Off the main thread, with the page held still until it is done: it
    /// signs the app, waits on the update-settings lock a launcher may be
    /// holding, and ends in a mirror pass that on a newly shared profile
    /// copies every chat both ways. On the main thread a few hundred chats
    /// stopped the window answering for as long as that took.
    ///
    /// The answer goes to the list by id, not through this page: the page may
    /// have been left, or the list changed, while it ran.
    private func install() {
        guard !installing else { return }
        var target = shortcut
        target.name = shortcut.name.trimmingCharacters(in: .whitespaces)
        target.folder = (folderDraft ?? shortcut.folder).trimmingCharacters(in: .whitespaces)
        let previous = shortcut
        let sourceDir = store.sourceDir(for: target)
        let list = store.shortcuts
        installing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try Installer.install(target, sourceDir: sourceDir, replacing: previous, among: list)
            }
            DispatchQueue.main.async {
                installing = false
                switch result {
                case .success(let bundle):
                    guard let index = store.shortcuts.firstIndex(where: { $0.id == target.id }) else { return }
                    store.shortcuts[index].name = target.name
                    store.shortcuts[index].folder = target.folder
                    store.shortcuts[index].installedName = target.name
                    folderDraft = nil
                    installedAt = bundle
                    refresh(store.shortcuts[index])
                case .failure(let failure):
                    errorTitle = L10n.text("Could not create the shortcut")
                    error = failure.localizedDescription
                }
            }
        }
    }

    /// Off the main thread: these hit the filesystem and run pgrep, neither of
    /// which belongs in a view update.
    private func refresh(_ current: Shortcut? = nil) {
        let target = current ?? shortcut
        let list = store.shortcuts
        DispatchQueue.global(qos: .utility).async {
            let bundle = ProfileOpener.bundle(for: target, among: list)
            let running = Graft.isRunning(profile: target.profileDir)
            let hasProfile = FileManager.default.fileExists(atPath: target.profileDir.path)
            DispatchQueue.main.async {
                installedAt = bundle
                isRunning = running
                profileExists = hasProfile
            }
        }
    }

    private func open() {
        guard installedAt != nil else { return }
        ProfileOpener.open(profile: shortcut.profileDir, shortcut: shortcut,
                           among: store.shortcuts) { failure in
            error = failure?.localizedDescription
        }
    }
}

/// The bars, one line each and all in one row, or a line saying there is
/// nothing to show yet. When the figure is from sits in the section's header
/// (`UsageSummary.header`), not in a row under the bars.
///
/// Fed from `UsageMonitor`, never from disk, so the figure a window shows is
/// the one the menu bar is showing for the same account.
struct UsageSummary: View {
    let entry: UsageMonitor.Entry?

    private var dimmed: Bool { entry?.isDimmed ?? false }

    var body: some View {
        if let usage = entry?.usage {
            VStack(alignment: .leading, spacing: 7) {
                if let fiveHour = usage.fiveHour {
                    UsageBar(label: "5 hours", percent: fiveHour,
                             resets: usage.fiveHourReset, dimmed: dimmed, inline: true)
                        .identified("five-hour")
                } else {
                    NoFiveHourLimit(font: .callout, dimmed: dimmed)
                }
                UsageBar(label: "Week", percent: usage.week,
                         resets: usage.weekReset, dimmed: dimmed, inline: true)
                    .identified("week")
                if let fable = usage.fable {
                    UsageBar(label: "Fable", percent: fable,
                             resets: usage.fableReset, dimmed: dimmed, inline: true)
                        .identified("fable")
                }
            }
        } else {
            Text("No usage reported yet")
                .font(.callout)
                .foregroundStyle(.secondary)
                .identified("no-usage")
        }
    }

    /// "Plan usage", its explanation, and on the right when the figure was
    /// taken with the button that asks again.
    static func header(for entry: UsageMonitor.Entry?, refresh: @escaping () -> Void) -> some View {
        SectionHeader(title: "Plan usage", info: explanation(for: entry), id: "usage-info") {
            if let entry {
                UsageFreshness(entry: entry, refresh: refresh)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Which of the two sources the figure came from. They answer differently
    /// enough to be worth naming: the endpoint is current whether or not that
    /// Claude is running, the file is as old as the last time it ran.
    static func explanation(for entry: UsageMonitor.Entry?) -> String {
        guard let entry, let usage = entry.usage else {
            return L10n.text("""
                Claude records how much of each window it has spent while it runs, \
                and the account itself is asked directly once its login is readable. \
                Neither has answered yet.
                """)
        }
        if entry.isLive {
            return L10n.text("""
                Asked of this account directly, using the login it already holds — \
                the same figure the menu bar is showing. It stays current whether or \
                not that Claude is running.
                """)
        }
        if usage.isStale, usage.fiveHour == nil {
            return L10n.text("""
                Recorded while this profile was last open, which was hours ago, so \
                the week may have moved since. Turn on live usage from the menu bar \
                to have the account asked instead.
                """)
        }
        if usage.isStale {
            return L10n.text("""
                Recorded while this profile was last open, which was long enough ago \
                that the five-hour window has since reset. Turn on live usage from the \
                menu bar to have the account asked instead.
                """)
        }
        return L10n.format("""
            Recorded by this profile at %@. It only updates while that Claude is \
            running, and the reset times are worked out from its own history.
            """, time.string(from: usage.sampled))
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()
}
