import AppKit
import CryptoKit
import Foundation

// Every test runs against a throwaway Application Support and Applications
// directory, so nothing here can reach a real profile or a real app.

var failures = 0
var checks = 0

enum Shared {
    static let updateRecovery = UpdateRecoveryMonitor()
}

final class ClaudeFeedFixture: URLProtocol {
    static var response = Data("{\"currentRelease\":\"1.2.4\"}".utf8)
    static var status = 200
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.response)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func check(_ condition: Bool, _ what: String) {
    checks += 1
    if condition {
        print("  ok    \(what)")
    } else {
        failures += 1
        print("  FAIL  \(what)")
    }
}

func section(_ name: String) {
    print("\n\(name)")
}

let fm = FileManager.default
let root = URL(fileURLWithPath: NSTemporaryDirectory())
    .appending(path: "claude-graft-tests-\(UUID().uuidString)")
let support = root.appending(path: "Application Support")
let apps = root.appending(path: "Applications")

try! fm.createDirectory(at: support, withIntermediateDirectories: true)
try! fm.createDirectory(at: apps, withIntermediateDirectories: true)

let stockImage = NSImage(size: NSSize(width: 128, height: 128))
stockImage.lockFocus()
NSColor.systemOrange.setFill()
NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: 120, height: 120),
             xRadius: 24, yRadius: 24).fill()
stockImage.unlockFocus()
let stockPNG = root.appending(path: "stock-icon.png")
let stockPNGData = stockImage.tiffRepresentation
    .flatMap(NSBitmapImageRep.init(data:))!
    .representation(using: .png, properties: [:])!
try! stockPNGData.write(to: stockPNG)

Graft.applicationSupportOverride = support
Installer.installDirectoryOverride = apps
Installer.registersWithLaunchServices = false
Installer.iconSourceOverride = stockPNG
// Nothing in a temporary directory can be made to run, and asking for real
// would answer differently depending on whether somebody had Claude open while
// the suite ran.
Graft.runningClaudesOverride = { [] }
// Claude Code's own settings take the relay's lines, so they are kept out of reach too.
CommandLineEnvironment.settingsFileOverride = root.appending(path: "claude-settings.json")

defer {
    Installer.iconSourceOverride = nil
    try? fm.removeItem(at: root)
}

// MARK: - Helpers

func makeProfile(_ name: String, account: String?, org: String? = nil,
                 chats: [String] = [], extras: [String: String] = [:]) -> URL {
    let profile = support.appending(path: name)
    try? fm.createDirectory(at: profile, withIntermediateDirectories: true)
    if let account {
        var config: [String: Any] = ["lastKnownAccountUuid": account]
        config["oauth:tokenCache"] = "token-for-\(name)"
        for (k, v) in extras { config[k] = v }
        let data = try! JSONSerialization.data(withJSONObject: config)
        try! data.write(to: profile.appending(path: "config.json"))
    }
    if let account, let org {
        for store in Graft.chatStores {
            let dir = profile.appending(path: store).appending(path: account).appending(path: org)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for chat in chats {
                try! "{}".write(to: dir.appending(path: "local_\(chat).json"), atomically: true, encoding: .utf8)
            }
        }
    }
    return profile
}

/// An application Graft did not create, of the kind that must never be touched.
func makeForeignApp(named name: String) -> URL {
    let bundle = apps.appending(path: "\(name).app")
    let binary = bundle.appending(path: "Contents/MacOS/Something")
    try? fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! "not ours".write(to: binary, atomically: true, encoding: .utf8)
    return bundle
}

func isIntact(_ foreign: URL) -> Bool {
    let binary = foreign.appending(path: "Contents/MacOS/Something")
    return (try? String(contentsOf: binary, encoding: .utf8)) == "not ours"
}

/// The shape every released version left on disk when it shared chats: the
/// profile's own set moved to the hidden sibling, and a link where they were.
/// Built by hand because nothing in this app makes one any more — which is the
/// point of the tests that use it, since a shortcut out in the world still has
/// one and has to be able to migrate off it.
func linkTheOldWay(_ folder: URL, to target: URL) {
    let stash = Graft.stashURL(for: folder)
    if Graft.exists(folder) { try! fm.moveItem(at: folder, to: stash) }
    try! fm.createSymbolicLink(at: folder, withDestinationURL: target)
}

func chatsVisible(to profile: URL) -> [String] {
    let store = profile.appending(path: "claude-code-sessions")
    guard let accounts = try? fm.contentsOfDirectory(atPath: store.path) else { return [] }
    var found: [String] = []
    for account in accounts where !account.hasPrefix(".") {
        let accountDir = store.appending(path: account)
        guard let orgs = try? fm.contentsOfDirectory(atPath: accountDir.path) else { continue }
        for org in orgs where !org.hasPrefix(".") {
            let files = (try? fm.contentsOfDirectory(atPath: accountDir.appending(path: org).path)) ?? []
            found += files.filter { $0.hasPrefix("local_") }
        }
    }
    return found.sorted()
}

func sourcePath(ofBundle bundle: URL) -> String? {
    guard let data = try? Data(contentsOf: bundle.appending(path: "Contents/Resources/graft.json")),
          let config = try? JSONDecoder().decode(GraftConfig.self, from: data)
    else { return nil }
    return config.sourceDir
}


// MARK: - Never touch anything Graft did not create

section("Foreign applications")
do {
    let claude = makeForeignApp(named: "Claude")
    let other = makeForeignApp(named: "Pages")

    check(Installer.installedBundle(for: Shortcut(name: "Pages")) == nil,
          "an app Graft did not create is not seen as installed")

    var reserved = false
    do { _ = try Installer.install(Shortcut(name: "Claude"), sourceDir: nil) }
    catch { reserved = true }
    check(reserved, "the name Claude is refused outright")
    check(isIntact(claude), "Claude.app is untouched after that attempt")

    var refused = false
    do { _ = try Installer.install(Shortcut(name: "Pages"), sourceDir: nil) }
    catch { refused = true }
    check(refused, "installing over another application is refused")
    check(isIntact(other), "that application is untouched")

    Installer.uninstall(Shortcut(name: "Pages"))
    check(isIntact(other), "uninstall leaves a foreign app of the same name alone")

    let store = ShortcutStore()
    store.shortcuts = [Shortcut(name: "Pages")]
    store.delete(store.shortcuts[0].id)
    check(isIntact(other), "deleting a shortcut named after a real app spares the app")
    check(store.shortcuts.isEmpty, "the shortcut is still removed from the list")

    var alsoReserved = false
    do { _ = try Installer.install(Shortcut(name: "Claude Graft"), sourceDir: nil) }
    catch { alsoReserved = true }
    check(alsoReserved, "the name Claude Graft is reserved too")

    do {
        _ = try Installer.install(Shortcut(name: "cLaUdE gRaFt"), sourceDir: nil)
        check(false, "a reserved application name is refused in any letter case")
    } catch Installer.InstallError.reservedName {
        check(true, "a reserved application name is refused in any letter case")
    } catch { check(false, "a reserved name was refused for the wrong reason") }
    do {
        _ = try Installer.install(Shortcut(name: "Work/Personal"), sourceDir: nil)
        check(false, "a shortcut name must be a single filename")
    } catch Installer.InstallError.invalidName {
        check(true, "a shortcut name must be a single filename")
    } catch { check(false, "a name containing a folder was refused for the wrong reason") }

    try? fm.removeItem(at: claude)
    try? fm.removeItem(at: other)
}


section("A config caught mid-write")
do {
    let main = makeProfile("Claude", account: "AAAA", org: "ORG-A", chats: ["shared"],
                           extras: ["userThemeMode": "dark", "locale": "en-GB"])
    let work = makeProfile("Claude-Work", account: "BBBB", org: "ORG-B", chats: ["mine"])

    // What a read landing part way through Claude's rename sees.
    let config = work.appending(path: "config.json")
    try! "{\"lastKnownAccountUuid\":\"BBBB\",\"oauth:tokenCache\":\"the-login\"".write(
        to: config, atomically: true, encoding: .utf8)

    Graft.graft(from: main, into: work)
    check((try? String(contentsOf: config, encoding: .utf8))?.contains("the-login") == true,
          "a config that will not parse is left as it is, login and all")
    check(chatsVisible(to: work) == ["local_mine.json"],
          "and the profile keeps reading its own chats")
    check(!Graft.isSymlink(work.appending(path: "claude-code-sessions")),
          "an account nothing can read is never taken for the source's own")

    // A profile that has never been signed in has no config at all, and
    // sharing the whole store is what that case is for.
    let fresh = support.appending(path: "Claude-Fresh")
    try! fm.createDirectory(at: fresh, withIntermediateDirectories: true)
    Graft.graft(from: main, into: fresh)
    check(chatsVisible(to: fresh) == ["local_shared.json"],
          "a profile with no config yet still shares the whole store")

    for profile in [main, work, fresh] { try? fm.removeItem(at: profile) }
}


// MARK: - Deleting a profile

section("Profile deletion")
do {
    let main = makeProfile("Claude", account: "AAAA", org: "ORG-A", chats: ["keep"])
    let work = makeProfile("Claude-Work", account: "BBBB", org: "ORG-B", chats: ["gone"])

    func refusal(_ url: URL) -> Graft.ProfileError? {
        do { try Graft.deleteProfile(url); return nil }
        catch let error as Graft.ProfileError { return error }
        catch { return nil }
    }

    check(refusal(main) == .mainProfile, "Claude's own profile is refused as the main profile")
    check(fm.fileExists(atPath: main.path), "it is still there")
    check(refusal(support.appending(path: "Some/Nested/Path")) == .outsideApplicationSupport,
          "a nested folder is refused")
    check(refusal(fm.homeDirectoryForCurrentUser) == .outsideApplicationSupport,
          "the home directory is refused")
    check(refusal(support) == .outsideApplicationSupport,
          "Application Support itself is refused")
    check(refusal(URL(fileURLWithPath: "/")) == .outsideApplicationSupport,
          "the root of the disk is refused")
    check(refusal(support.appending(path: "Claude/../Claude")) == .mainProfile,
          "a path that walks back round to the main profile is still refused")
    check(refusal(support.appending(path: "claude")) == .mainProfile,
          "so is the main profile spelt in lower case")
    check(fm.fileExists(atPath: main.path), "which is still there")

    let graftOwn = support.appending(path: "ClaudeGraft")
    try? fm.createDirectory(at: graftOwn, withIntermediateDirectories: true)
    let graftMarker = graftOwn.appending(path: "graft-deletion-marker")
    try? Data("x".utf8).write(to: graftMarker)
    check(refusal(graftOwn) == .graftFolder, "Graft's own folder is refused")
    check(refusal(support.appending(path: "claudegraft")) == .graftFolder,
          "and so is it in lower case")
    check(fm.fileExists(atPath: graftMarker.path), "and what Graft keeps there survives")
    try? fm.removeItem(at: graftMarker)

    let store = ShortcutStore()
    let linked = Shortcut(name: "Linked Profile", source: .own)
    let follower = Shortcut(name: "Linked Follower", source: .shortcut(linked.id))
    try! fm.createSymbolicLink(at: linked.profileDir, withDestinationURL: main)
    let bundle = Installer.bundleURL(for: linked)
    let resources = bundle.appending(path: "Contents/Resources")
    try! fm.createDirectory(at: resources, withIntermediateDirectories: true)
    let config = GraftConfig(profileDir: linked.profileDir.path, sourceDir: nil)
    try! JSONEncoder().encode(config).write(to: resources.appending(path: "graft.json"))
    store.shortcuts = [linked, follower]
    check(store.delete(linked.id, deletingProfile: true) != nil,
          "removing a shortcut together with a folder that resolves to Claude's own is refused")
    check(store.shortcut(linked.id) != nil && Installer.isGraftBundle(bundle) && Graft.exists(linked.profileDir)
            && store.shortcut(follower.id)?.source == .shortcut(linked.id),
          "a refused profile removal keeps the shortcut, its app, its folder and its borrowers")
    try? fm.removeItem(at: linked.profileDir)
    try? fm.removeItem(at: bundle)

    let invalid = Shortcut(name: "Invalid Folder", folder: "Claude/../Claude-Work", source: .own)
    store.shortcuts = [invalid]
    check(store.delete(invalid.id, deletingProfile: true) != nil && store.shortcut(invalid.id) != nil
            && Graft.isDirectory(work),
          "a stored folder containing a path cannot remove a neighboring profile")

    var keeper = Shortcut(name: "Work", source: .main)
    keeper.folder = "Claude-Work"
    var sameFolder = Shortcut(name: "Work Copy", source: .main)
    sameFolder.folder = "Claude-Work"
    store.shortcuts = [keeper, sameFolder]

    let message = store.delete(keeper.id, deletingProfile: true)
    check(message != nil, "deleting a profile another shortcut uses is reported")
    check(fm.fileExists(atPath: work.path), "and the profile survives")
    check(store.shortcuts.count == 1, "the shortcut itself is still removed")

    let clean = store.delete(sameFolder.id, deletingProfile: true)
    check(clean == nil, "the last shortcut may delete its profile")
    check(!fm.fileExists(atPath: work.path), "the profile folder is gone")
    check(store.shortcuts.isEmpty, "and so is the shortcut")

    // Keeping the profile is the other path.
    let kept = makeProfile("Claude-Kept", account: "CCCC", org: "ORG-C")
    var keepShortcut = Shortcut(name: "Keep", source: .own)
    keepShortcut.folder = "Claude-Kept"
    store.shortcuts = [keepShortcut]
    store.delete(keepShortcut.id, deletingProfile: false)
    check(fm.fileExists(atPath: kept.path), "deleting the shortcut alone keeps the profile")

    let cased = makeProfile("Claude-Cased", account: "DDDD", org: "ORG-D", chats: ["kept"])
    var upper = Shortcut(name: "Cased", source: .own)
    upper.folder = "Claude-Cased"
    var lower = Shortcut(name: "cased", source: .own)
    lower.folder = "claude-cased"
    store.shortcuts = [upper, lower]
    check(store.delete(lower.id, deletingProfile: true) != nil,
          "a shortcut whose folder differs from another's only in case is sharing it")
    check(fm.fileExists(atPath: cased.path), "so the profile both read survives")

    var open = Shortcut(name: "Open One", source: .own)
    open.folder = "Claude-Open-One"
    store.shortcuts = [open]
    check(store.deletionRefusal(of: open, deletingProfile: true, isOpen: true) != nil,
          "deleting the profile of a Claude that is open is refused before anything goes")
    check(store.deletionRefusal(of: open, deletingProfile: false, isOpen: true) == nil,
          "while deleting only its shortcut is not")
    check(store.deletionRefusal(of: open, deletingProfile: true, isOpen: false) == nil,
          "and neither is deleting a closed one's profile")
    var twin = Shortcut(name: "Twin", source: .own)
    twin.folder = "claude-open-one"
    store.shortcuts = [open, twin]
    check(store.deletionRefusal(of: open, deletingProfile: true, isOpen: true) == nil,
          "a folder another shortcut shares is kept anyway, so the shortcut alone may go")
    let window = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/App/ContentView.swift"), encoding: .utf8)) ?? ""
    check(window.contains("store.deletionRefusal(of: shortcut, deletingProfile: alsoProfile,")
            && window.contains("pendingDeletionIsOpen = Graft.isRunning(profile: shortcut.profileDir)")
            && window.contains("if !pendingDeletionIsOpen {"),
          "the window asks whether the Claude is open before offering to delete its profile, and again before deleting")

    try? fm.removeItem(at: cased)
    try? fm.removeItem(at: main)
    try? fm.removeItem(at: kept)
}


// MARK: - Guarding against self-reference

section("Self-reference")

do {
    // A profile grafted from itself would stash every file it owns and leave
    // links pointing at their own empty names.
    let profile = makeProfile("Claude-Selfie", account: "AAAA", org: "ORG1", chats: ["1"])
    try! "kept".write(to: profile.appending(path: "window-state.json"), atomically: true, encoding: .utf8)

    Graft.graft(from: profile, into: profile)

    check(!Graft.isSymlink(profile.appending(path: "window-state.json")),
          "grafting a profile from itself changes nothing")
    check((try? String(contentsOf: profile.appending(path: "window-state.json"), encoding: .utf8)) == "kept",
          "and its own files are untouched")
    let store = profile.appending(path: "claude-code-sessions/AAAA/ORG1")
    check(fm.fileExists(atPath: store.appending(path: "local_1.json").path),
          "and its chats are still there")

    check(!Graft.relink(target: profile, at: profile), "relink refuses a link to itself")
    check(Graft.isDirectory(profile), "the folder survives that too")
}

do {
    let profile = makeProfile("Claude-Loop", account: "BBBB", org: "ORG2")
    var shortcut = Shortcut(name: "Loop", folder: "Claude-Loop", source: .own)
    shortcut.installedName = nil
    var thrown: Error?
    do { _ = try Installer.install(shortcut, sourceDir: profile) }
    catch { thrown = error }
    check(thrown != nil, "installing a shortcut sourced from its own profile is refused")
}


// MARK: - Folder names

section("Profile folder names")

check(Graft.validateFolder("Claude-Work") == nil, "an ordinary folder name is fine")
check(Graft.validateFolder("") != nil, "an empty one is not")
check(Graft.validateFolder("  ") != nil, "nor is whitespace")
check(Graft.validateFolder("../Claude") != nil, "nor one that climbs out")
check(Graft.validateFolder("a/b") != nil, "nor one with a separator")
check(Graft.validateFolder(".hidden") != nil, "nor a hidden name")
check(Graft.validateFolder("Claude") != nil, "Claude's own folder is refused")
check(Graft.validateFolder("ClaudeGraft") != nil, "and so is Graft's own")
check(Graft.validateFolder("claude") != nil, "Claude's folder is refused in any case, as the disk ignores it")
check(Graft.validateFolder("CLAUDEGRAFT") != nil, "and so is Graft's")
check(Graft.validateFolder("Claude-claude") == nil, "a name merely containing Claude is still fine")

do {
    var shortcut = Shortcut(name: "Escapee", folder: "../Escaped", source: .own)
    shortcut.installedName = nil
    var thrown: Error?
    do { _ = try Installer.install(shortcut, sourceDir: nil) } catch { thrown = error }
    check(thrown != nil, "a shortcut with a path for a folder cannot be installed")
    check(!fm.fileExists(atPath: support.appending(path: "../Escaped").path),
          "and nothing is created outside Application Support")
}


section("Borrowed credentials")

do {
    // The endpoint is Anthropic's own; a token must never go anywhere else.
    check(UsageAPI.endpoint.host == "api.anthropic.com", "usage is read from Anthropic")
    check(UsageAPI.endpoint.scheme == "https", "over https")

    // The shared session's cache keeps each request beside its answer, its
    // Authorization header included, in a file anyone running as the person
    // can read, so a borrowed token never goes near it.
    check(UsageAPI.session.configuration.urlCache == nil
            && UsageAPI.session.configuration.requestCachePolicy == .reloadIgnoringLocalCacheData,
          "a borrowed token goes out through a session that writes nothing down")
    let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let sourceFiles = (fm.enumerator(at: repoRoot.appending(path: "Sources"), includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
    let usingShared = sourceFiles.filter {
        (try? String(contentsOf: $0, encoding: .utf8))?.contains("URLSession.shared") == true
    }
    check(sourceFiles.count > 10 && usingShared.isEmpty,
          "nothing in the app sends a request through the shared session and its cache")
    // On macOS 27 listing or removing WebKit stores crashes a process in which
    // no store has done any work yet, and launch lists them before any page
    // exists: every pane that reaches claude.ai took Graft down on opening.
    let storeCalls = sourceFiles.map { url -> (String, String) in
        (url.lastPathComponent, (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }.filter { $0.1.contains("WKWebsiteDataStore.fetchAllDataStoreIdentifiers")
        || $0.1.contains("WKWebsiteDataStore.remove(forIdentifier")
        || $0.1.contains("WKWebsiteDataStore.allDataStoreIdentifiers") }
    let launch = (try? String(contentsOf: repoRoot.appending(path: "Sources/App/ClaudeGraftApp.swift"),
                              encoding: .utf8)) ?? ""
    check(launch.contains("URLCache.shared.removeAllCachedResponses()"),
          "and a launch empties that cache, so a token an older version left in it goes")

    // A profile with no cached login yields nothing rather than throwing.
    let bare = makeProfile("Claude-NoLogin", account: "AAAA")
    check((try? ClaudeCredentials.token(for: bare, prompting: .no)) ?? nil == nil,
          "a profile with no stored login has no token")

    // Claude renames a new config over the old, and a read landing between
    // the two sees a file that is there and will not parse.
    let midWrite = makeProfile("Claude-MidWrite", account: "AAAA")
    try? Data(#"{"oauth:tokenCacheV2": "djEw"#.utf8).write(to: midWrite.appending(path: "config.json"))
    var caught: Error?
    do { _ = try ClaudeCredentials.tokens(for: midWrite, prompting: .no) } catch { caught = error }
    check(caught as? ClaudeCredentials.Failure == .configUnreadable,
          "a config caught mid-write is a read to try again, not a profile with no login")

    // The two scopes are asked for separately: reading usage needs one, sending
    // a message needs the other.
    check(ClaudeCredentials.usageScope != ClaudeCredentials.inferenceScope,
          "reading usage and running the model are different permissions")
}


// MARK: - Usage pool

section("Usage pool")

do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let hour: TimeInterval = 60 * 60
    let day = 24 * hour
    let prefix = "anthropic-ratelimit-unified-"
    func stamp(_ offset: TimeInterval) -> String { String(Int(now.timeIntervalSince1970 + offset)) }

    let read = PoolLimits.parse([
        (prefix + "5h-utilization", "0.42"), (prefix + "5h-reset", stamp(2 * hour)),
        (prefix + "7d-utilization", "0.9"), (prefix + "7d-reset", stamp(3 * day)),
        (prefix + "status", "allowed"),
    ], now: now)
    check(read?.fiveHour == 0.42 && read?.week == 0.9,
          "an answer's headers give the account's two windows as fractions")
    check(read?.weekReset == now.addingTimeInterval(3 * day) && read?.fiveHourReset == now.addingTimeInterval(2 * hour),
          "and when each resets, in seconds since 1970")
    check(read != nil && read?.refusedUntil == nil, "an allowed answer leaves the account open")
    check(PoolLimits.parse([(prefix + "status", "rejected")], now: now)?.refusedUntil == now.addingTimeInterval(60),
          "a refusal that names no reset closes the account for a minute")
    check(PoolLimits.parse([("content-type", "application/json")], now: now) == nil,
          "an answer that never reached the model teaches nothing about the account")
    check(PoolLimits.parse([("Anthropic-RateLimit-Unified-5h-Utilization", "0.5")], now: now)?.fiveHour == 0.5,
          "header names are matched whatever their case")
    let percent = PoolLimits(fiveHourPercent: 34, fiveHourReset: nil, weekPercent: 71, weekReset: nil, observed: now)
    check(abs(percent.fiveHour - 0.34) < 1e-9 && abs(percent.week - 0.71) < 1e-9,
          "the usage endpoint's percentages become the same fractions")

    func limits(five: Double = 0.1, fiveReset: TimeInterval? = nil, week: Double = 0.1,
                weekReset: TimeInterval?, refused: TimeInterval? = nil) -> PoolLimits {
        PoolLimits(fiveHour: five, fiveHourReset: fiveReset.map { now + $0 }, week: week,
                   weekReset: weekReset.map { now + $0 }, refusedUntil: refused.map { now + $0 },
                   observed: now)
    }
    func order(_ accounts: [PoolPolicy.Account], prefer: [String] = []) -> [String] {
        PoolPolicy.order(own: "own", accounts: accounts, prefer: prefer, now: now)
    }
    let soon = PoolPolicy.Account(id: "soon", limits: limits(weekReset: day), usable: true)
    let later = PoolPolicy.Account(id: "later", limits: limits(weekReset: 5 * day), usable: true)
    let own = PoolPolicy.Account(id: "own", limits: limits(weekReset: 3 * day), usable: true)
    check(order([later, own, soon]) == ["soon", "own", "later"],
          "the account whose week resets soonest is asked first, its own included")
    let spent = PoolPolicy.Account(id: "soon", limits: limits(five: 0.99, fiveReset: 2 * hour, weekReset: day),
                                   usable: true)
    check(order([later, own, spent]) == ["own", "later"],
          "an account with its five hours spent is passed over until they reset")
    let rolled = PoolPolicy.Account(id: "soon", limits: limits(five: 0.99, fiveReset: -hour, weekReset: day),
                                    usable: true)
    check(order([later, own, rolled]).first == "soon",
          "and is back at the front once the window it spent has reset")
    let weekGone = PoolPolicy.Account(id: "soon", limits: limits(week: 1, weekReset: day), usable: true)
    check(!order([own, weekGone]).contains("soon"), "a spent week is passed over too")
    let refusing = PoolPolicy.Account(id: "soon", limits: limits(weekReset: day, refused: 30 * 60), usable: true)
    check(!order([own, refusing]).contains("soon"),
          "an account the service refused is left alone until the time it named")
    let unheard = PoolPolicy.Account(id: "unheard", limits: nil, usable: true)
    check(order([unheard, later]) == ["later", "unheard", "own"],
          "an account nobody has heard from goes after every one with a known reset")
    check(order([PoolPolicy.Account(id: "other", limits: nil, usable: true),
                 PoolPolicy.Account(id: "own", limits: nil, usable: true)]) == ["own", "other"],
          "with nothing known about anyone, a request stays with the account that sent it")
    check(order([own, PoolPolicy.Account(id: "soon", limits: limits(weekReset: day), usable: false)]) == ["own"],
          "an account whose login cannot be used lends nothing")
    let fullOwn = PoolPolicy.Account(id: "own", limits: limits(five: 1, fiveReset: hour, weekReset: 3 * day),
                                     usable: true)
    check(order([fullOwn, later]) == ["later", "own"],
          "a sender with no room of its own is still the last resort, so the service decides")
    func held(by holder: String?, moved assigned: String? = nil, bound: Bool = false) -> [String] {
        PoolPolicy.preferred(assigned: assigned, holder: holder, bound: bound, own: "own")
    }
    check(order([later, own, soon], prefer: held(by: "later")).first == "later",
          "a conversation stays on the account that answered it last, whatever its model and however long it sat")
    check(order([own, spent, later], prefer: held(by: "soon")).first == "own",
          "but not on one that has since run out of room")
    check(order([later, own, soon], prefer: held(by: "later", moved: "own")) == ["own", "later", "soon"],
          "a conversation moved by hand goes where it was put, ahead of where it was answered")
    check(held(by: nil, bound: true) == ["own"] && held(by: "later", bound: true) == ["later"],
          "a request only its writer can read stays with its sender when nobody is known to have answered it")
    check(held(by: nil).isEmpty && order([later, own, soon], prefer: held(by: nil)).first == "soon",
          "and a new conversation goes where the ranking says")

    // A side chat's transcript: its conversation's lines, then its own.
    do {
        let sideChat = "5f0c2a8e-3b1d-4c6f-9a7e-2d4b6c8e0f1a", asked = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        let before = "7e6d5c4b-3a29-4180-9f8e-7d6c5b4a3928"
        func came(_ session: String, _ entries: [[String: String]]) -> String {
            let line: [String: Any] = ["v": 1, "sessionId": session,
                                       "sessions": entries.map { $0.merging(["type": "claude_code_session"]) { old, _ in old } }]
            let rest = String(decoding: try! JSONSerialization.data(withJSONObject: line, options: .sortedKeys), as: UTF8.self)
            return #"{"type":"derived-from","# + rest.dropFirst()
        }
        let itsOwn = came(sideChat, [["id": asked, "via": "compact"], ["id": asked, "via": "fork"],
                                     ["id": asked, "via": "launch", "started": sideChat],
                                     ["id": before, "via": "launch", "started": sideChat]])
        let copied = came(asked, [["id": before, "via": "fork"], ["id": asked, "via": "compact"]])
        let quoted = #"{"type":"user","message":{"role":"user","content":"\n{\"type\":\"derived-from\",\"sessionId\":\""#
            + sideChat + #"\"}"},"sessionId":""# + sideChat + #""}"#
        func launched(_ session: String, _ lines: [String]) -> [String] {
            PoolLineage.launchers(of: session, transcript: Data(lines.joined(separator: "\n").utf8))
        }
        check(launched(sideChat, [copied, itsOwn, quoted]) == [asked, before],
              "a side chat's transcript names the conversation it was asked beside, and what that one came from after it")
        check(launched(sideChat, [copied, quoted]).isEmpty && launched(asked, [copied, itsOwn]).isEmpty,
              "a line copied in with the conversation, or quoted in a message, says nothing of who started a session")
        let lineage = Graft.claudeProjects.appending(path: "-Users-test-lineage")
        try! fm.createDirectory(at: lineage, withIntermediateDirectories: true)
        try! Data(([copied, itsOwn].joined(separator: "\n") + "\n").utf8)
            .write(to: lineage.appending(path: "\(sideChat).jsonl"))
        check(PoolLineage.launchers(of: sideChat) == [asked, before] && PoolLineage.launchers(of: asked).isEmpty
                && PoolLineage.launchers(of: "../\(sideChat)").isEmpty,
              "it is read from the transcript filed under the session's own id, and nothing is read for an id that is not one")
        let fork = "c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f"
        let turn = #"{"type":"user","message":{"role":"user","content":""# + String(repeating: "x", count: 64 * 1024) + #""}}"#
        let long = [came(fork, [["id": asked, "via": "fork"], ["id": asked, "via": "launch", "started": fork]])]
            + Array(repeating: turn, count: Int(PoolLineage.reach) / (64 * 1024) + 8)
        try! Data((long.joined(separator: "\n") + "\n").utf8).write(to: lineage.appending(path: "\(fork).jsonl"))
        check(PoolLineage.launchers(of: fork) == [asked],
              "a fork's line is written first, and is still found with more of the conversation after it than is read back")
    }
    func home(_ accounts: [PoolPolicy.Account], prefer: [String] = [], first: [String] = []) -> [String] {
        PoolPolicy.order(own: "own", accounts: accounts, prefer: prefer, first: first, ownFirst: true, now: now)
    }
    check(home([later, own, soon]) == ["own", "soon", "later"],
          "told to begin at home, a new conversation starts on its sender's account whatever the resets say")
    check(home([later, own, soon], first: ["later"]) == ["own", "later", "soon"],
          "and whatever order somebody set, which is where it goes once its own account is spent")
    check(home([fullOwn, later, soon]) == ["soon", "later", "own"],
          "a sender with no room of its own begins by the order as before")
    check(home([later, own, soon], prefer: held(by: "later")).first == "later",
          "a conversation another account has answered stays there, though its sender has room again")
    check(home([later, own, soon], prefer: held(by: nil, moved: "soon")) == ["soon", "own", "later"],
          "and one moved by hand still goes where it was put")
    func spendLentFirst(_ accounts: [PoolPolicy.Account], prefer: [String] = [], first: [String] = []) -> [String] {
        PoolPolicy.order(own: "own", accounts: accounts, prefer: prefer, first: first, ownLast: true, now: now)
    }
    check(spendLentFirst([own, later, soon]) == ["soon", "later", "own"],
          "told to spend lent accounts first, the sender's own goes after every lent one with room, though its week resets sooner")
    check(spendLentFirst([own, later, soon], first: ["later"]) == ["later", "soon", "own"],
          "and after the order somebody set")
    let fullSoon = PoolPolicy.Account(id: "soon", limits: limits(five: 1, fiveReset: hour, weekReset: day), usable: true)
    check(spendLentFirst([own, fullSoon]) == ["own"],
          "with every lent account full, the sender's own answers")
    check(spendLentFirst([own, later, soon], prefer: held(by: "own")).first == "own",
          "a conversation its own account answered stays there while it has room")
    func ranked(_ accounts: [PoolPolicy.Account], first: [String] = [], family: String? = nil) -> [String] {
        PoolPolicy.order(own: "own", accounts: accounts, first: first, family: family, now: now)
    }
    check(ranked([later, own, soon], first: ["later"]) == ["later", "soon", "own"],
          "an account somebody put first is used before the ones whose weeks reset sooner")
    check(ranked([later, own, soon], first: ["own", "later"]) == ["own", "later", "soon"],
          "the order given is kept among the accounts it names, and the rest follow by their resets")
    check(ranked([later, own, spent], first: ["soon"]) == ["own", "later"],
          "an account put first with no room left is passed over like any other")
    var fableSpent = soon
    fableSpent.limits?.models = ["fable": PoolLimits.Window(used: 1, reset: now + 2 * day)]
    check(ranked([later, own, fableSpent], first: ["soon"], family: "fable") == ["own", "later"]
            && ranked([later, own, fableSpent], first: ["soon"], family: "opus").first == "soon",
          "an account put first and out of one model is skipped for that model and still first for the others")
    var fableBack = soon
    fableBack.limits?.models = ["fable": PoolLimits.Window(used: 1, reset: now - hour)]
    check(ranked([own, fableBack], family: "fable").first == "soon",
          "a week of one model that has reset counts as empty")
    var lacking = soon
    lacking.shut = true
    check(ranked([own, lacking, later]) == ["own", "later"],
          "an account that refused the model being asked for is left out for it")
    check(PoolRequest.family(of: "claude-opus-5-5") == "opus" && PoolRequest.family(of: "claude-fable-5-2[1m]") == "fable"
            && PoolRequest.family(of: "claude-3-5-sonnet-20241022") == "sonnet" && PoolRequest.family(of: nil) == nil,
          "a model's family is its name without the version, wherever the name sits")
    let oneModel = [(prefix + "status", "rejected"), (prefix + "reset", stamp(hour)),
                    (prefix + "representative-claim", "seven_day_overage_included")]
    check(PoolPolicy.outcome(status: 429, headers: oneModel, borrowed: true, now: now) == .modelExhausted(until: now + hour),
          "a refusal naming a limit that counts one model closes the account for that model alone")
    check(PoolLimits.parse(oneModel, now: now).map { $0.refusedUntil == nil } == true
            && PoolLimits.parse([(prefix + "status", "rejected"), (prefix + "reset", stamp(hour)),
                                 (prefix + "representative-claim", "seven_day")], now: now)?.refusedUntil == now + hour,
          "and leaves it open to every other, where a refusal for the whole week closes it")
    check(PoolPolicy.nextWeekReset(now - day, now: now) == now + 6 * day,
          "a weekly reset that has passed is followed by one a week later")

    check(PoolPolicy.outcome(status: 429, headers: [("retry-after", "30")], borrowed: true, now: now)
            == .exhausted(until: now + 30),
          "a refusal for lack of room moves on, for as long as the service asked")
    check(PoolPolicy.outcome(status: 429, headers: [(prefix + "status", "rejected"), (prefix + "reset", stamp(hour))],
                             borrowed: false, now: now) == .exhausted(until: now + hour),
          "or until the reset it named")
    check(PoolRequest.wantsCredits(Data(#"{"type":"error","error":{"type":"rate_limit_error","details":{"error_code":"credits_required"}}}"#.utf8))
            && PoolRequest.wantsCredits(Data(#"{"error":{"message":"Usage credits are required for this model."}}"#.utf8)),
          "a refusal for a model the plan sells apart is known by its code or its words")
    check(!PoolRequest.wantsCredits(Data(#"{"type":"error","error":{"type":"rate_limit_error","message":"Too many requests."}}"#.utf8))
            && !PoolRequest.wantsCredits(Data()),
          "and a busy service's refusal, or one that cannot be read, is not taken for it")
    check(PoolPolicy.outcome(status: 401, headers: [], borrowed: true, now: now) == .loginRefused,
          "a borrowed login that is refused is not lent again")
    check(PoolPolicy.outcome(status: 401, headers: [], borrowed: false, now: now) == .deliver,
          "a sender's own refusal reaches it untouched")
    check([400, 403, 404].allSatisfy {
              PoolPolicy.outcome(status: $0, headers: [], borrowed: true, now: now) == .refusedForAccount },
          "a request another account cannot serve goes back to the one it came from")
    check([400, 403, 404].allSatisfy {
              PoolPolicy.outcome(status: $0, headers: [], borrowed: false, now: now) == .deliver },
          "and on that account it is delivered as the service answered it")
    check([200, 500, 529].allSatisfy {
              PoolPolicy.outcome(status: $0, headers: [], borrowed: true, now: now) == .deliver },
          "an answer, or a service that is down for everyone, is passed straight back")

    check(PoolRequest.isInference(method: "POST", target: "/v1/messages?beta=true"),
          "a message to the model is the request worth moving")
    check(!PoolRequest.isInference(method: "POST", target: "/v1/messages/count_tokens?beta=true"),
          "counting tokens is not")
    check(!PoolRequest.isInference(method: "GET", target: "/v1/messages"), "nor is anything but a POST")
    check(!PoolRequest.isInference(method: "POST", target: "/api/oauth/profile"),
          "nor anything under the account's own API")
    let upload = Data(#"{"model":"claude-x","messages":[{"content":[{"type":"document","source":{"type":"file","file_id":"file_1"}}]}]}"#.utf8)
    check(PoolRequest.mustStayWithSender(body: upload, contentEncoding: nil),
          "a request naming an uploaded file stays with the account holding the file")
    let artifact = Data(#"{"model":"claude-x","messages":[{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"artifact","input":{"container":"{\"kind\":\"project\",\"id\":\"p1\"}"}}]}]}"#.utf8)
    check(!PoolRequest.mustStayWithSender(body: artifact, contentEncoding: nil),
          "an artifact tool's container argument does not pin inference to its account")
    check(PoolRequest.mustStayWithSender(body: Data(#"{"container":{"id":"c1"},"messages":[]}"#.utf8), contentEncoding: nil),
          "the API's real container still stays with its account")
    check(PoolRequest.mustStayWithSender(body: Data(#"{"container":"c1","messages":[]}"#.utf8), contentEncoding: nil),
          "and so does one named by its id alone")
    let artifactObject = Data(#"{"model":"claude-x","messages":[{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"artifact","input":{"container":{"id":"p1","kind":"project"}}}]}]}"#.utf8)
    check(!PoolRequest.mustStayWithSender(body: artifactObject, contentEncoding: nil),
          "an artifact argument written as an object with an id pins nothing either")
    check(PoolRequest.mustStayWithSender(body: Data(#"{"model":"claude-x","messages":["#.utf8), contentEncoding: nil),
          "a body that cannot be read cannot be shown to refer to nothing, so it stays")
    let quoted = Data(#"{"messages":[{"content":"what is \"file_id\": for"}]}"#.utf8)
    check(!PoolRequest.mustStayWithSender(body: quoted, contentEncoding: nil),
          "the same key quoted inside a prompt pins nothing")
    check(PoolRequest.mustStayWithSender(body: quoted, contentEncoding: "gzip"),
          "a compressed body cannot be read, so it is not moved")
    check(!PoolRequest.mustStayWithSender(body: quoted, contentEncoding: "identity"),
          "an uncompressed one can be")
    let reasoned = Data(#"{"model":"claude-sonnet-5-5","messages":[{"role":"assistant","content":[{"type":"thinking","thinking":"…","signature":"x"}]}]}"#.utf8)
    check(PoolRequest.carriesBoundReasoning(body: reasoned),
          "a conversation carrying reasoning back is held to the account that wrote it")
    check(PoolRequest.carriesBoundReasoning(body: Data(#"{"model":"claude-haiku-5-5","messages":[{"content":[{"type":"redacted_thinking","data":"x"}]}]}"#.utf8)),
          "and so is one carrying reasoning the service wrote out of sight")
    check(!PoolRequest.carriesBoundReasoning(body: Data(#"{"model":"claude-sonnet-5-5","thinking":{"type":"adaptive"},"messages":[{"role":"user","content":"hi"}]}"#.utf8)),
          "a new conversation asking to reason has none yet to lose, so it may go anywhere")
    check(!PoolRequest.carriesBoundReasoning(body: Data(#"{"model":"claude-sonnet-5-5","messages":[{"content":"what does \"type\":\"thinking\" mean"}]}"#.utf8)),
          "the words quoted inside a prompt hold nothing")
    check(!PoolRequest.carriesBoundReasoning(body: Data(String(decoding: reasoned, as: UTF8.self)
              .replacingOccurrences(of: "claude-sonnet-5-5", with: "claude-opus-5-5[1m]").utf8)),
          "a model whose reasoning was seen surviving the move is routed as before")
    check(PoolRequest.carriesBoundReasoning(body: Data(String(decoding: reasoned, as: UTF8.self)
              .replacingOccurrences(of: "claude-sonnet-5-5", with: "claude-next-1").utf8)),
          "while one nobody has measured is taken to be bound")
    check(PoolRequest.model(in: upload) == "claude-x", "the model is read off the request for the record")
    check(PoolRequest.bearer(in: [("authorization", "Bearer abc ")]) == "abc",
          "the bearer is found whatever the field's case")
    check(PoolRequest.bearer(in: [("Authorization", "Basic abc")]) == nil, "and only a bearer counts")

    let sent = HTTPHead.parse(Data("""
        POST /v1/messages?beta=true HTTP/1.1\r
        Host: api.anthropic.com\r
        Content-Length: 12\r
        Connection: keep-alive, x-hop\r
        X-Hop: 1\r
        Authorization: Bearer mine\r
        X-Claude-Code-Session-Id: s1\r
        \r

        """.utf8))
    check(sent?.requestBody == .length(12), "a request's length is read from its head")
    check(HTTPHead.parse(Data("POST / HTTP/1.1\r\nContent-Length: 3\r\nContent-Length: 4\r\n\r\n".utf8))?
            .requestBody == nil,
          "two lengths that disagree are refused rather than guessed between")
    check(HTTPHead.parse(Data("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8))?.requestBody
            == .chunked,
          "a chunked request is read as chunks")
    check(HTTPHead.parse(Data("GET /ws HTTP/1.1\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\n\r\n".utf8))?
            .asksToUpgrade == true,
          "a request for a socket is known as one, so the relay passes it on rather than rebuilding it")
    check(HTTPHead.parse(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\n\r\n".utf8))?.asksToUpgrade == false,
          "while an Upgrade the connection does not name asks for nothing a server would honour")
    let stream = HTTPHead.parse(Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n".utf8))
    check(stream?.responseBody(to: "POST") == .untilClose,
          "a stream with neither a length nor chunks runs until the connection closes")
    check(stream?.responseBody(to: "HEAD") == HTTPBody.none, "an answer to HEAD has no body whatever it says")
    check(HTTPHead.parse(Data("HTTP/1.1 204 No Content\r\nContent-Length: 10\r\n\r\n".utf8))?
            .responseBody(to: "POST") == HTTPBody.none,
          "and neither has a 204")
    if let sent {
        let lent = String(decoding: HTTPMessage.request(sent, body: Data("hello".utf8),
                                                        authorization: "Bearer theirs"), as: UTF8.self)
        check(lent.contains("Authorization: Bearer theirs\r\n") && !lent.contains("mine"),
              "a lent request carries the lender's token and not the sender's")
        check(lent.contains("X-Claude-Code-Session-Id: s1\r\n"), "every end-to-end field goes on as it came")
        check(!lent.lowercased().contains("x-hop") && !lent.lowercased().contains("connection:"),
              "the hop's own fields, and any it names, do not")
        check(lent.contains("Content-Length: 5\r\n") && lent.hasSuffix("\r\n\r\nhello"),
              "the body goes whole, with a length of its own")
        let kept = String(decoding: HTTPMessage.request(sent, body: Data("hello".utf8), authorization: nil),
                          as: UTF8.self)
        check(kept.contains("Authorization: Bearer mine\r\n"), "a request kept by its sender keeps its own token")
    }

    let wire = Data("5\r\nhello\r\n6;x=1\r\n world\r\n0\r\nTrailer: y\r\n\r\nNEXT".utf8)
    var framing = ChunkedFraming()
    var payload: Data? = Data()
    var used = 0
    var malformed = false
    for byte in wire where !framing.isDone {
        do { used += try framing.consume(Data([byte]), collecting: &payload) } catch { malformed = true; break }
    }
    check(!malformed && framing.isDone && payload == Data("hello world".utf8),
          "a chunked body is read whole however its bytes arrive")
    check(used == wire.count - 4, "and nothing after its end is taken from the next message")
    var broken = ChunkedFraming()
    var ignored: Data?
    check((try? broken.consume(Data("zz\r\n".utf8), collecting: &ignored)) == nil, "a chunk size that is not hex is refused")
    var longLine = ChunkedFraming()
    let extensionLine = Data(("0;" + String(repeating: "a", count: 16384) + "\r\n").utf8)
    check((try? longLine.consume(extensionLine, collecting: &ignored)) == nil,
          "a chunk line has the same size limit when it arrives in one read")

    let member = PoolMember(id: "main", name: "Claude", identify: [UsagePool.digest("token")], token: "token",
                            limits: percent)
    let command = PoolCommand(configure: PoolConfiguration(enabled: true, members: [member], ownFirst: true))
    let delivered = (try? JSONEncoder().encode(command))
        .flatMap { try? JSONDecoder().decode(PoolCommand.self, from: $0) }
    check(delivered?.configure == command.configure, "the pool reaches the relay exactly as Graft described it")

    // Replacing a relay. A relay holds the logins it was last given, and a new
    // one knows none until it is told, so only a Graft that can tell it
    // everything replaces one.
    func relayAnswering(_ line: String) -> String {
        let path = NSTemporaryDirectory() + "graft-\(getpid())-\(UUID().uuidString.prefix(6)).sock"
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = PoolSocket.unixAddress(path)!
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        listen(listener, 1)
        DispatchQueue.global().async {
            let client = accept(listener, nil, nil)
            _ = PoolSocket.readLine(client, limit: 1 << 20)
            _ = PoolSocket.writeAll(client, Data((line + "\n").utf8))
            close(client)
            close(listener)
            unlink(path)
        }
        return path
    }
    let today = PoolStatus(binary: "today", pid: 1, started: Date(), enabled: true, configured: true,
                           members: [], recent: [], sessions: [], openExchanges: 0)
    let todayLine = String(decoding: try! JSONEncoder().encode(today), as: UTF8.self)
    check(UsagePoolController.ask(PoolCommand(), at: relayAnswering(todayLine)).reply == .running(binary: "today"),
          "a relay that answers in this release's shape is known by its binary")
    // A release that dropped fields this one requires: no sessions, no count
    // of open exchanges.
    let older = #"{"binary":"older","pid":1,"started":0,"enabled":true,"configured":true,"members":[],"recent":[]}"#
    check(UsagePoolController.ask(PoolCommand(), at: relayAnswering(older)).reply == .unreadable,
          "one answering in an older shape is still a relay, one whose status cannot be read")
    check(UsagePoolController.ask(PoolCommand(), at: NSTemporaryDirectory() + "graft-nobody.sock").reply == .nobody,
          "and a socket nobody listens on is no relay at all")
    check(String(decoding: try! JSONEncoder().encode(PoolCommand(quit: true)), as: UTF8.self) == #"{"quit":true}"#,
          "the quit sent to a relay that cannot be read is bare, which every relay since 2.0.0 reads")

    let step = UsagePoolController.relayStep
    check(step(.unreadable, "today", true) == .replace,
          "a relay whose status cannot be read is asked to step aside, rather than a second started beside it")
    check(step(.running(binary: "older"), "today", true) == .replace,
          "and so is one built from another binary, by a Graft that can tell its successor everything")
    check(step(.running(binary: "older"), "today", false) == .keep && step(.unreadable, "today", false) == .keep,
          "but a Graft shut out of the keychain leaves either with the logins it was lending")
    check(step(.running(binary: "today"), "today", true) == .keep && step(.running(binary: "today"), "today", false) == .keep,
          "a relay built from this binary is kept whatever this Graft can read")
    check(step(.nobody, "today", false) == .start && step(.nobody, "today", true) == .start,
          "and with none at all one is started either way, since a Claude pointed at no relay has no Claude Code")

    // A config caught mid-write reads as a login that cannot be read, and the
    // relay would forget who that Claude is for the pass.
    let whole: UsagePoolController.Login = (.ready, ["digest"], "token", "org")
    let caughtMidWrite: UsagePoolController.Login = (.unreadable, [], nil, nil)
    let carried = UsagePoolController.steady(caughtMidWrite, kept: (whole, now.addingTimeInterval(-30)), now: now)
    check(carried.state == .ready && carried.identify == ["digest"] && carried.token == "token",
          "a login caught mid-write is lent as it was last read whole")
    check(UsagePoolController.steady(caughtMidWrite, kept: (whole, now.addingTimeInterval(-3600)), now: now).state
            == .unreadable,
          "but not for long: a file still unreadable after ten minutes is not a rename")
    check(UsagePoolController.steady((.signedOut, [], nil, nil), kept: (whole, now.addingTimeInterval(-30)), now: now).state
            == .signedOut,
          "and a login read whole always says what it says")
    check(UsagePool.digest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
          "a login is known to the relay by its SHA-256 alone")

    // One login can sit in two organizations, each with its own allowance.
    let personal = Allowance(account: "login", organization: "org-a")
    let team = Allowance(account: "login", organization: "org-b")
    let unseen = Allowance(account: "login")
    check(Allowance.names(["main": personal, "account:login": unseen,
                           "other": Allowance(account: "else", organization: "org-a")])
            == ["main": "login", "account:login": "login", "other": "else"],
          "a login seen in one organization is one allowance, whoever knows the organization")
    let split = Allowance.names(["main": personal, "two": team, "account:login": unseen])
    check(split["main"] == "login/org-a" && split["two"] == "login/org-b",
          "the same login in two organizations is two allowances")
    check(split["account:login"] == "login", "and one whose organization nobody has seen is neither of them")
    check(personal.isSame(as: unseen) && unseen.isSame(as: team) && !personal.isSame(as: team)
            && !personal.isSame(as: Allowance(account: "else", organization: "org-a")),
          "an organization nobody has seen is taken for the other's, and a different one never is")
    check(ClaudeCredentials.organization(in: "acct:AAAA|client:ORG-1:https://api.anthropic.com:user:inference user:profile")
            == "org-1"
            && ClaudeCredentials.organization(in: "client:org-2:https://api.anthropic.com:user:inference") == "org-2"
            && ClaudeCredentials.organization(in: "client:https://api.anthropic.com:user:inference") == nil
            && ClaudeCredentials.organization(in: "something else") == nil,
          "a cached login names its organization, with or without the account in front of it")
    func cached(_ value: String, _ organization: String?, lasting: TimeInterval) -> ClaudeCredentials.Token {
        ClaudeCredentials.Token(value: value, expires: now.addingTimeInterval(lasting), plan: nil,
                                scopes: [UsagePool.lendingScope], organization: organization)
    }
    let both = [cached("a", "org-a", lasting: 3600), cached("b", "org-b", lasting: 7200)]
    check(UsagePoolController.lent(from: both, inUse: "org-a")?.value == "a",
          "a profile holding a login for each of two organizations lends the one it is using")
    check(UsagePoolController.lent(from: both, inUse: nil)?.value == "b"
            && UsagePoolController.lent(from: both, inUse: "org-c")?.value == "b",
          "and the newest when nothing says which, or the one in use has no login")
    check(ClaudeCredentials.inUse(both, organization: "ORG-A").map(\.value) == ["a"]
            && ClaudeCredentials.inUse(both + [cached("c", nil, lasting: 60)], organization: "org-b").map(\.value) == ["b", "c"],
          "its figures are asked for with the login of the organization it is in, or one that names none")
    check(ClaudeCredentials.inUse(both, organization: nil).count == 2
            && ClaudeCredentials.inUse(both, organization: "org-c").count == 2,
          "and with any it holds where nothing says which, or that organization has none")
    let reading = { (file: String) in
        (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/App/" + file), encoding: .utf8)) ?? ""
    }
    func signedIn(_ id: String, _ organization: String?, named: String? = nil) -> PoolAccount {
        PoolAccount(id: id, accountUuid: "login", email: "one@example.com", organizationName: organization,
                    organizationUuid: organization, scopes: [], expires: now, added: now, sealed: "", name: named)
    }
    let twice = [signedIn("account:login", "Personal"), signedIn("account:login/team", "Team")]
    check(twice[0].title(among: twice) == "one@example.com · Personal"
            && twice[1].title(among: twice) == "one@example.com · Team",
          "two organizations of one address each say which they are")
    check(twice[0].title(among: [twice[0]]) == "one@example.com"
            && signedIn("x", "Team", named: "Work").title(among: twice) == "Work",
          "and an address here once, or an account somebody named, reads as it did")

    // A program Claude Code starts has the proxy and not the authority.
    let claudeApp = "/Applications/Claude.app/Contents/"
    let code = "/Users/x/Library/Application Support/Claude/claude-code/2.1.330/claude.app/Contents/MacOS/claude"
    let started = [claudeApp + "Helpers/disclaimer", claudeApp + "MacOS/Claude"]
    func opened(_ lineage: [String]) -> Bool { PoolPeer.isOpened(lineage) { $0.hasPrefix(claudeApp) } }
    check(opened([code] + started) && opened(started),
          "Claude Code as Claude starts it has its connection to the service opened")
    check(!opened(["/usr/bin/curl", "/bin/zsh", code] + started) && !opened(["/usr/bin/python3", code] + started),
          "a program Claude Code started is passed through unopened, since it would refuse the certificate")
    check(opened([code, "/bin/zsh", code] + started), "unless it is Claude Code again")
    check(opened(["/Users/x/.local/share/claude/versions/2.1.317", "/bin/zsh", code] + started)
            && opened(["/opt/homebrew/bin/claude", "/bin/zsh", "/usr/bin/env", code] + started),
          "and so is the claude command a session runs, as te review's checks do, though it is another build")
    check(opened(["/usr/bin/curl", "/bin/zsh", "/sbin/launchd"]) && opened([]),
          "and one not traced to Claude at all is opened as it always was")
    let terminal = ["/bin/zsh", "/usr/bin/login", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"]
    let cask = "/opt/homebrew/Caskroom/claude-code@latest/2.1.332/claude"
    let native = "/Users/x/.local/share/claude/versions/2.1.332"
    let bundled = "/Applications/Editor.app/Contents/Resources/node_modules/"
        + "@anthropic-ai/claude-agent-sdk-darwin-arm64/claude"
    check(opened([cask] + terminal) && opened([native] + terminal)
            && opened([bundled, "/Applications/Editor.app/Contents/MacOS/Editor"]),
          "Claude Code started from a terminal or by another app is opened, however it was installed")
    check(!opened(["/usr/bin/curl", "/bin/zsh", cask] + terminal) && !opened(["/usr/bin/python3", native] + terminal),
          "and a program it starts is passed through, as under Claude")
    check(opened([native, "/bin/zsh", cask] + terminal), "unless that is Claude Code again")
    var lent = UsageSharing()
    lent.lenders = ["main": ["account:a", "account:b"]]
    check(UsagePoolController.mirrored(lent, commandLineOnly: false).lenders["cli"] == ["account:a", "account:b"],
          "the claude command borrows what the main Claude borrows without anyone setting it")
    lent.lenders["main"] = ["account:b"]
    lent.lenders["cli"] = ["account:a", "account:b"]
    check(UsagePoolController.mirrored(lent, commandLineOnly: false).lenders["cli"] == ["account:b"]
            && UsagePoolController.mirrored(UsageSharing(), commandLineOnly: false).lenders["cli"] == nil,
          "and follows it when an account goes, to nothing when the main Claude borrows nothing")
    lent.commandLineOff = true
    lent.lenders["cli"] = nil
    check(UsagePoolController.mirrored(lent, commandLineOnly: false).lenders["cli"] == nil,
          "but stays off once turned off")
    lent.commandLineOff = nil
    lent.lenders = ["cli": ["account:a"]]
    check(UsagePoolController.mirrored(lent, commandLineOnly: true).lenders["cli"] == ["account:a"],
          "and without Claude installed the command is the main account, whose own list is kept")
    check(!PoolPeer.isClaudeCode("/Applications/Claude.app/Contents/MacOS/Claude")
            && !PoolPeer.isClaudeCode("/opt/homebrew/bin/node") && !PoolPeer.isClaudeCode("/Users/x/claude/notes"),
          "Claude itself, node, and a folder that only sounds like Claude Code are not taken for it")
    let relayCertificate = UsagePool.certificateFile.path
    check(PoolPeer.trustsRelay(nil, certificate: relayCertificate) && PoolPeer.trustsRelay([:], certificate: relayCertificate)
            && PoolPeer.trustsRelay(["NODE_EXTRA_CA_CERTS": relayCertificate], certificate: relayCertificate),
          "Claude Code started with no certificate of its own, or with the relay's, takes the relay's from its settings")
    check(!PoolPeer.trustsRelay(["NODE_EXTRA_CA_CERTS": "/Users/x/corporate.pem"], certificate: relayCertificate),
          "and one started with another takes none from them, so it is passed through")
    func kernelTable(_ arguments: [String], _ environment: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: Int32(arguments.count).littleEndian) { Array($0) }
        bytes += Array("/opt/homebrew/bin/claude".utf8) + [0, 0, 0, 0]
        for text in arguments + environment { bytes += Array(text.utf8) + [0] }
        return bytes + [0] + Array("executable_path=/opt/homebrew/bin/claude".utf8) + [0]
    }
    let table = kernelTable(["claude", "--resume"], ["HOME=/Users/x", "NODE_EXTRA_CA_CERTS=/certs/a=b.pem", "STRAY"])
    check(PoolPeer.environment(inArguments: table) == ["HOME": "/Users/x", "NODE_EXTRA_CA_CERTS": "/certs/a=b.pem"],
          "the environment a program started with is read past its path and arguments, up to the first gap")
    check(PoolPeer.environment(inArguments: Array(table.prefix(30))) == nil && PoolPeer.environment(inArguments: []) == nil,
          "and a table cut short says nothing rather than something wrong")
    check(PoolPeer.startingEnvironment(of: getpid())?["PATH"] == ProcessInfo.processInfo.environment["PATH"],
          "this process's own is read from the kernel")
    check(!PoolPeer.claudeCodeStarted(before: Date(timeIntervalSince1970: 0)),
          "and no Claude Code running began before there were any")
    let listening = socket(AF_INET, SOCK_STREAM, 0), calling = socket(AF_INET, SOCK_STREAM, 0)
    var loopback = sockaddr_in()
    loopback.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    loopback.sin_family = sa_family_t(AF_INET)
    loopback.sin_addr.s_addr = inet_addr("127.0.0.1")
    func port(of descriptor: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        return UInt16(bigEndian: address.sin_port)
    }
    func with(_ address: sockaddr_in, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }
    _ = with(loopback) { bind(listening, $0, $1) }
    listen(listening, 1)
    var far = loopback
    far.sin_port = port(of: listening).bigEndian
    let connected = with(far) { connect(calling, $0, $1) } == 0
    check(connected && PoolPeer.holders(local: port(of: calling), remote: port(of: listening)) == [getpid()],
          "the program at the other end of a loopback connection is found by its two ports")
    check(PoolPeer.lineage(of: getpid()).first.map { ($0 as NSString).lastPathComponent }
            == (CommandLine.arguments[0] as NSString).lastPathComponent
            && PoolPeer.lineage(of: getpid()).count > 1,
          "and its executable is read with every parent's above it")
    close(calling)
    close(listening)
    check(PoolEnvironment.lines == ["HTTPS_PROXY": "http://127.0.0.1:47823",
                                    "NODE_EXTRA_CA_CERTS": UsagePool.certificateFile.path],
          "Claude Code is pointed at a port on this Mac alone, and told to trust the relay's own certificate")
    check(UsagePool.certificateFile.path.hasSuffix("ClaudeGraft/pool/relay-ca.pem"),
          "which is kept with Graft's state")

    // Claude Code run outside Claude reads the same two lines from its own settings.
    let settings = root.appending(path: "home/.claude/settings.json")
    CommandLineEnvironment.settingsFileOverride = settings
    func settingsText() -> String { (try? String(contentsOf: settings, encoding: .utf8)) ?? "" }
    func lay(_ text: String) { try! Data(text.utf8).write(to: settings) }
    let proxy = PoolEnvironment.proxyValue, authority = PoolEnvironment.certificateValue
    check(CommandLineEnvironment.putIn() == .written && settingsText() == """
        {
          "env": {
            "HTTPS_PROXY": "\(proxy)",
            "NODE_EXTRA_CA_CERTS": "\(authority)"
          }
        }

        """,
          "putting them in makes the folder and the file, holding the two lines alone")
    lay("""
        {
          "spinnerTipsEnabled": false,
          "env": {
            "DISABLE_TELEMETRY": "1",
            "HTTPS_PROXY": "\(proxy)"
          },
          "permissions": {"allow": ["Bash(ls:*)"], "deny": []},
          "note": "caf\\u00e9",
          "cleanupPeriodDays": 30
        }
        """)
    let others = """
          "permissions": {
            "allow": [
              "Bash(ls:*)"
            ],
            "deny": []
          },
          "note": "caf\\u00e9",
          "cleanupPeriodDays": 30
        }
        """
    check(CommandLineEnvironment.putIn() == .written && settingsText() == """
        {
          "spinnerTipsEnabled": false,
          "env": {
            "DISABLE_TELEMETRY": "1",
            "HTTPS_PROXY": "\(proxy)",
            "NODE_EXTRA_CA_CERTS": "\(authority)"
          },

        """ + others,
          "both go in beside the person's own, and every other setting keeps its place and its text")
    check(CommandLineEnvironment.takeOut() == .written && settingsText() == """
        {
          "spinnerTipsEnabled": false,
          "env": {
            "DISABLE_TELEMETRY": "1"
          },

        """ + others,
          "and taking them out leaves the person's own")
    lay("{\"spinnerTipsEnabled\": false}\n")
    CommandLineEnvironment.putIn()
    CommandLineEnvironment.takeOut()
    check(settingsText() == "{\n  \"spinnerTipsEnabled\": false\n}\n", "a block left empty goes with them")

    let theirs = "{\"env\": {\"https_proxy\": \"http://proxy.example.com:8080\"}}"
    lay(theirs)
    lay("{\"env\": {\"HTTPS_PROXY\": \"\(proxy)\", \"NODE_EXTRA_CA_CERTS\": \"/Users/x/corporate.pem\"}}")
    let mixed = CommandLineEnvironment.read()
    check(mixed?.conflict == PoolEnvironment.certificateName && mixed?.holding == true,
          "a certificate of the person's own beside Graft's proxy is read as both")
    check(UsagePoolController.settleCommandLine(wanted: true, relayReady: true, reading: mixed)
            == .conflict(PoolEnvironment.certificateName)
            && settingsText() == "{\n  \"env\": {\n    \"NODE_EXTRA_CA_CERTS\": \"/Users/x/corporate.pem\"\n  }\n}",
          "and the command line is not shared there, with Graft's own line taken back out")
    let commented = "{\n  // mine\n  \"env\": {}\n}\n"
    lay(commented)
    lay("{\"env\": \"HTTPS_PROXY\"}")

    lay("{}\n")
    func settled(wanted: Bool, relayReady: Bool) -> UsagePoolController.CommandLineState {
        UsagePoolController.settleCommandLine(wanted: wanted, relayReady: relayReady,
                                              reading: CommandLineEnvironment.read())
    }
    CommandLineEnvironment.putIn()

    let dotfiles = root.appending(path: "dotfiles/claude-settings.json")
    try? fm.createDirectory(at: dotfiles.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data("{}\n".utf8).write(to: dotfiles)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dotfiles.path)
    try? fm.removeItem(at: settings)
    try! fm.createSymbolicLink(at: settings, withDestinationURL: dotfiles)
    CommandLineEnvironment.putIn()
    try? fm.createDirectory(at: UsagePool.directory, withIntermediateDirectories: true)
    try? fm.removeItem(at: CommandLineEnvironment.recordFile)
    CommandLineEnvironment.takeOut(now: Date(timeIntervalSince1970: 1_000))
    check(CommandLineEnvironment.takenOut() == Date(timeIntervalSince1970: 1_000),
          "taking the lines out notes when, for any Claude Code that read them before then")
    check(!CommandLineEnvironment.stillPointing() && CommandLineEnvironment.takenOut() == nil,
          "and the note goes once nothing that old is running")
    try? fm.removeItem(at: settings)
    CommandLineEnvironment.settingsFileOverride = root.appending(path: "claude-settings.json")
    check(CommandLineEnvironment.quoted("a \"b\" \\ c\n\u{01}") == "\"a \\\"b\\\" \\\\ c\\n\\u0001\""
            && CommandLineEnvironment.decoded(CommandLineEnvironment.quoted("é ✓ \u{01}")) == "é ✓ \u{01}",
          "a value is written as JSON.stringify writes it, and reads back as it was")

    let secret = Data(("{\"claudeAiOauth\":{\"accessToken\":\"access-for-the-command-line\",\"refreshToken\":\"r\","
        + "\"expiresAt\":1767225600000,\"scopes\":[\"user:inference\"]}}\n").utf8)
    check(CommandLineLogin.token(in: secret) == .found(digest: UsagePool.digest("access-for-the-command-line"),
                                                        expires: Date(timeIntervalSince1970: 1_767_225_600)),
          "the command line's login is known by its token's digest alone, with when it runs out")
    check(CommandLineLogin.token(in: Data("{\"claudeAiOauth\":{}}".utf8)) == nil
            && CommandLineLogin.token(in: Data("not json".utf8)) == nil,
          "and an item holding no token is no login")
    let credentials = CommandLineLogin.credentialsFile
    try! Data("{\"claudeAiOauth\":{\"accessToken\":\"kept-in-a-file\",\"expiresAt\":1767225600000}}".utf8)
        .write(to: credentials)
    check(CommandLineLogin.token(fromKeychain: (44, Data())) == .found(digest: UsagePool.digest("kept-in-a-file"),
                                                                     expires: Date(timeIntervalSince1970: 1_767_225_600)),
          "a login Claude Code kept in its file, with no keychain item, is read from the file")
    check(CommandLineLogin.token(fromKeychain: (0, secret)) == CommandLineLogin.token(in: secret),
          "and an item in the keychain wins over the file, as Claude Code reads them")
    check(CommandLineLogin.token(fromKeychain: (36, Data())) == .unreadable
            && CommandLineLogin.token(fromKeychain: nil) == .unreadable,
          "a keychain that cannot be read decides nothing, whatever the file holds")
    try? fm.removeItem(at: credentials)
    check(CommandLineLogin.token(fromKeychain: (44, Data())) == .signedOut,
          "with neither an item nor a file, the command line is signed out")
    let commandLineConfig = root.appending(path: "home/.claude.json")
    Graft.claudeConfigFileOverride = commandLineConfig
    try! JSONSerialization.data(withJSONObject: ["oauthAccount": [
        "accountUuid": "cli-account", "organizationUuid": "cli-org",
        "emailAddress": "cli@example.com", "organizationName": "Team",
    ]]).write(to: commandLineConfig)
    check(CommandLineLogin.account() == CommandLineLogin.Account(account: "cli-account", organization: "cli-org",
                                                                 email: "cli@example.com", organizationName: "Team"),
          "its account is read off its own config, with the address and organization it shows")
    try! Data("{}".utf8).write(to: commandLineConfig)
    check(CommandLineLogin.account() == nil, "and a command line never signed in has none")
    Graft.claudeConfigFileOverride = nil
    check(CommandLineLogin.Account(account: "a", organization: "o", email: "cli@example.com",
                                   organizationName: "Team").signedIn
            == L10n.format("Signed in as %@ · %@", "cli@example.com", "Team")
            && CommandLineLogin.Account(account: "a", organization: "o", email: "cli@example.com",
                                        organizationName: "cli@example.com's Organization").signedIn
            == L10n.format("Signed in as %@", "cli@example.com"),
          "the page names a team the login works in, but not the organization a personal account is named after")

    UsagePoolController.claudeMissingOverride = false
    let pool = UsagePoolController()
    let main = UsagePoolController.mainKey
    check(pool.sharing == UsageSharing() && pool.accounts.isEmpty,
          "a machine that never shared usage has nothing set up")
    pool.addLender("second", to: main)
    check(pool.lenders(of: main) == ["second"], "a Claude is given an account to draw on")
    pool.addLender("second", to: main)
    pool.addLender(main, to: main)
    check(pool.lenders(of: main) == ["second"], "once, and never itself")
    check(UsagePoolController().lenders(of: main) == ["second"], "what each Claude draws on is kept between launches")
    check(pool.lenders(of: "second").isEmpty, "lending to a Claude does not make it a borrower")
    pool.removeLender("second", from: main)
    check(pool.sharing.lenders.isEmpty, "a Claude given nothing has no entry left")
    let cli = UsagePoolController.commandLineKey
    pool.addLender("second", to: main)
    check(UsagePoolController().lenders(of: cli) == ["second"] && pool.borrowers(of: "second") == [main, cli],
          "the command line draws on what the main Claude draws on without being set up, and keeps it between launches")
    pool.setCommandLineSharing(false)
    check(UsagePoolController().lenders(of: cli).isEmpty && pool.borrowers(of: "second") == [main]
            && UsagePoolController().sharing.commandLineOff == true,
          "until it is turned off, which is kept between launches too")
    pool.setCommandLineSharing(true)
    check(pool.lenders(of: cli) == ["second"], "and turned back on, it follows the main Claude again")
    let fromTerminal = UsagePoolController.Chat(id: "s", title: nil, claude: cli, servedBy: nil, assigned: nil,
                                                choices: [], lastAt: now, passedOver: false)
    check(pool.name(of: cli) == "Claude Code CLI" && UsagePoolController.isCommandLine(fromTerminal),
          "it goes by that name, and a conversation of its own is known for one")
    pool.removeLender("second", from: main)
    check(pool.sharing.lenders.isEmpty, "and with the main Claude given nothing, it has no entry left either")

    func account(_ id: String, uuid: String?, sealed: String) -> PoolAccount {
        PoolAccount(id: id, accountUuid: uuid, email: "\(uuid ?? "x")@example.com", organizationName: nil,
                    scopes: [AccountSignIn.scope], expires: now + 365 * day, added: now, sealed: sealed)
    }
    pool.add(account("account:a", uuid: "a", sealed: "first"), to: main)
    pool.add(account("account:other-id", uuid: "a", sealed: "second"), to: main)
    check(pool.accounts.count == 1 && pool.accounts.first?.id == "account:a" && pool.accounts.first?.sealed == "second",
          "one account signed in twice is one entry, holding the newer login")
    check(pool.lenders(of: main) == ["account:a"], "and is lent once")
    check(pool.name(of: "account:a") == "a@example.com" && pool.name(of: main) == "Claude",
          "a signed-in account goes by its address, Claude's own profile by its name")
    pool.add(account("account:a", uuid: "a", sealed: "third"), to: "elsewhere")
    pool.removeLender("account:a", from: main)
    check(pool.accounts.count == 1, "an account another Claude still draws on is kept")
    pool.removeLender("account:a", from: "elsewhere")
    check(pool.accounts.isEmpty && UsagePoolController().accounts.isEmpty,
          "and goes, login and all, when nothing draws on it any more")

    pool.add(account("account:a", uuid: "a", sealed: "first"), to: main)
    pool.rename("account:a", to: "  Work  ")
    check(pool.name(of: "account:a") == "Work" && UsagePoolController().accounts.first?.name == "Work",
          "a signed-in account can be given a name, which is kept between launches")
    pool.recolour("account:a", to: .violet)
    check(pool.preset(of: "account:a") == .violet && UsagePoolController().accounts.first?.iconPreset == .violet,
          "and a colour of its own")
    check(pool.drawnOn(by: main) == ["account:a"] && pool.address(of: "account:a") == "a@example.com",
          "a Claude lists each account it draws on besides its own, by the address it signs in with")
    check(pool.accountsAlone(besides: [main]).isEmpty && pool.accountsAlone(besides: []).map(\.id) == ["account:a"],
          "an account listed under a Claude is not listed again alone, and one under no Claude shown still is")
    check(pool.autoStartKey(of: "account:a") == "account:a" && pool.autoStartKey(of: main) == main,
          "an account's Auto-start goes by the account, wherever it is listed")
    pool.learn(addresses: ["someone-else": "else@example.com"])
    check(pool.address(of: main) == nil, "a Claude whose login has not said whose it is shows no address")
    var again = account("account:fresh", uuid: "a", sealed: "renewed")
    again.scopes = AccountSignIn.scopes
    pool.renew("account:a", with: again)
    let renewed = pool.accounts.first
    check(pool.accounts.count == 1 && renewed?.id == "account:a" && renewed?.sealed == "renewed"
            && renewed?.scopes == AccountSignIn.scopes && renewed?.name == "Work" && renewed?.iconPreset == .violet
            && pool.lenders(of: main) == ["account:a"],
          "signing an account in again replaces its login, and leaves its name, its colour and who draws on it alone")
    pool.renew("account:nobody", with: again)
    check(pool.accounts.count == 1, "and signs nothing in that was not here already")
    pool.add(account("account:other-id", uuid: "a", sealed: "added"), to: main)
    check(pool.accounts.first?.name == "Work" && pool.accounts.first?.sealed == "added",
          "adding it a second time keeps its name too")
    pool.rename("account:a", to: "a@example.com")
    check(pool.accounts.first?.name == nil && pool.name(of: "account:a") == "a@example.com",
          "an account named for its own address goes by its address")
    pool.rename("account:a", to: "Work")
    pool.rename("account:a", to: "   ")
    check(pool.accounts.first?.name == nil, "as does one whose name is cleared")
    check(pool.borrowers(of: "account:a") == [main, cli] && pool.borrowers(of: "account:nobody").isEmpty,
          "an account knows which Claudes draw on it, the command line included")
    check(pool.accountsAlone.map(\.id) == ["account:a"],
          "one that no Claude here is signed in to is listed by itself")
    let noFigures = pool.entry(forAccount: "account:a")
    check(noFigures?.id == "account:a" && noFigures?.name == "a@example.com" && noFigures?.usage == nil
            && noFigures?.mayStartSession == true && pool.entry(forAccount: "account:nobody") == nil,
          "an account nothing has been heard from has a row under its name, and no figures yet")
    check(!pool.needsSignIn("account:a") && !pool.needsSignIn(main) && !pool.needsAttention("account:a"),
          "nothing is asked to sign in again before its login has been looked at")
    let onWeb = WebUsage.Held(reading: UsageAPI.Reading(fiveHour: 12, week: 40, fable: 68), fetched: Date())
    // Another reading of the same files, so the checks below see none of it.
    let webPool = UsagePoolController()
    webPool.learn(web: onWeb, for: "account:a")
    webPool.learn(web: onWeb, for: "account:gone")
    let webEntry = webPool.entry(forAccount: "account:a")
    check(webEntry?.usage?.fable == 68 && webEntry?.usage?.week == 40 && webEntry?.isLive == true,
          "what an account's claude.ai sign-in says of it is shown as its figures, its Fable week included")
    check(webPool.seenOnWeb["account:gone"] == nil, "and nothing is kept for an account no longer signed in")

    let said = PoolLimits(fiveHour: 0.42, fiveHourReset: now + hour, week: 0.18, weekReset: now + day,
                          refusedUntil: nil, observed: now)
    let shown = UsagePoolController.usage(from: said)
    check(shown.fiveHour == 42 && shown.week == 18 && shown.fiveHourReset == now + hour
            && shown.weekReset == now + day && shown.sampled == now,
          "what the service says on an answer is shown as the percentages the usage endpoint gives")
    var windowless = said
    windowless.fiveHour = 0
    windowless.fiveHourReset = nil
    check(UsagePoolController.usage(from: windowless).fiveHour == nil,
          "and an answer naming no five-hour reset is an account with no five-hour window")
    var withFable = shown
    withFable.fable = 7
    check(UsagePoolController.usage(from: said, keeping: withFable).fable == 7,
          "a figure the answers never carry is kept from the last time it was asked")

    var lapsed = account("account:old", uuid: "old", sealed: "x")
    // By the clock, which is what the login is held to: `now` here is a date to come.
    lapsed.expires = Date().addingTimeInterval(-day)
    var readLapsed = true
    do { _ = try UsageMonitor.token(of: lapsed, prompting: .no) } catch ClaudeCredentials.Failure.expired {
        readLapsed = false
    } catch {}
    check(!readLapsed, "a login past its date is never read out of its seal")
    check(UsageMonitor.failureLine(ClaudeCredentials.Failure.expired, signedIn: true)
            != UsageMonitor.failureLine(ClaudeCredentials.Failure.expired),
          "an account's lapsed login says to sign in again, having no Claude to open")
    check(UsageMonitor.Entry(name: "Work", profile: UsageMonitor.Entry.noProfile, usage: shown, isRunning: false,
                             refreshed: now, account: "account:a").freshness(now: now)
            != UsageMonitor.Entry(name: "Claude", profile: Graft.mainProfile, usage: shown, isRunning: false,
                                  refreshed: now).freshness(now: now),
          "figures heard on an account's answer are not passed off as a profile's own record")

    pool.addLender("account:a", to: "elsewhere")
    pool.remove(account: "account:a")
    check(pool.accounts.isEmpty && pool.sharing.lenders.isEmpty && UsagePoolController().accounts.isEmpty,
          "removing an account takes it out of every Claude at once, and its login with it")

    try? fm.createDirectory(at: Graft.mainProfile, withIntermediateDirectories: true)
    let mainConfig = Graft.mainProfile.appending(path: "config.json")
    let hadConfig = fm.fileExists(atPath: mainConfig.path)
    if !hadConfig {
        try! Data(#"{"lastKnownAccountUuid":"a"}"#.utf8).write(to: mainConfig)
        check(pool.sameAccount(as: main, besides: "elsewhere") == nil,
              "nothing is known of a Claude's account until a pass has read it, which no view does")
        pool.learnAccounts(UsagePoolController.readAccounts([(main, Graft.mainProfile)])
            .mapValues { Allowance(account: $0) })
        pool.add(account("account:a", uuid: "a", sealed: "s"), to: "elsewhere")
        check(pool.sameAccount(as: "account:a", besides: "elsewhere") == main,
              "an account signed in here that a Claude already holds is named as the same account")
        check(pool.sameAccount(as: "account:a", besides: main) == nil, "but not to the Claude that holds it")
        pool.removeLender("account:a", from: "elsewhere")
        try? fm.removeItem(at: mainConfig)
    }

    // Sealing the way Claude's own store seals, with a key made up here.
    let key = Data((0..<16).map { UInt8($0 * 7 + 1) })
    let plain = Data(#"{"A":"1"}"#.utf8)
    let sealed = ClaudeCredentials.seal(plain, key: key)
    check(sealed.flatMap { ClaudeCredentials.unseal($0, key: key) } == plain,
          "a value sealed with Claude's key opens with it")
    check(sealed != nil && sealed == ClaudeCredentials.seal(plain, key: key)
            && Data(base64Encoded: sealed!)?.prefix(3) == Data("v10".utf8),
          "and seals the same every time, in Claude's own format, so a launcher can recognise it")
    check(ClaudeCodeEnvironment.seal(["B": "/x/y", "A": "1"], key: key)
            .flatMap { ClaudeCredentials.unseal($0, key: key) } == Data(#"{"A":"1","B":"/x/y"}"#.utf8),
          "variables are written compact and in order, slashes left alone, the way Claude writes them")

    let profiles = support.appending(path: "PoolProfiles")
    func profile(_ name: String, _ object: [String: Any]?) -> URL {
        let url = profiles.appending(path: name)
        try? fm.removeItem(at: url)
        try! fm.createDirectory(at: url, withIntermediateDirectories: true)
        if let object {
            try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
                .write(to: url.appending(path: PoolEnvironment.fileName))
        }
        return url
    }
    func seal(_ variables: [String: String]) -> String { ClaudeCodeEnvironment.seal(variables, key: key)! }
    func variables(_ value: String?) -> [String: String]? {
        value.flatMap { ClaudeCredentials.unseal($0, key: key) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
    }
    let lines = PoolEnvironment.lines

    let empty = profile("empty", nil)
    if let reading = ClaudeCodeEnvironment.read(empty, wanted: true, key: key) {
        check(!reading.holding && reading.entry.plain == nil && variables(reading.entry.pooled) == lines,
              "a Claude with no Code environment yet gets one holding just the two lines")
    } else { check(false, "a Claude with no Code environment yet gets one holding just the two lines") }

    let existing = ["FOO": "bar", "PATH_EXTRA": "/opt/x"]
    let kept = profile("kept", ["envVars": seal(existing), "tmpDirOverride": NSNull()])
    if let reading = ClaudeCodeEnvironment.read(kept, wanted: true, key: key) {
        check(!reading.holding && reading.entry.plain == seal(existing),
              "what a Claude already holds is recognised byte for byte")
        check(variables(reading.entry.pooled) == existing.merging(lines) { $1 },
              "and the lines go in beside its own variables, which stay as they were")
    } else { check(false, "what a Claude already holds is recognised byte for byte") }

    let holdingProfile = profile("holding", ["envVars": seal(existing.merging(lines) { $1 })])
    if let reading = ClaudeCodeEnvironment.read(holdingProfile, wanted: false, key: key) {
        check(reading.holding && variables(reading.entry.plain) == existing,
              "a Claude holding the lines can be given back exactly what it had without them")
    } else { check(false, "a Claude holding the lines can be given back exactly what it had without them") }
    let bare = profile("bare", ["envVars": seal(lines)])
    if let reading = ClaudeCodeEnvironment.read(bare, wanted: false, key: key), reading.holding {
        check(reading.entry.plain == nil, "and one that had nothing before gets nothing back")
    } else { check(false, "and one that had nothing before gets nothing back") }

    let ownProxy = ["https_proxy": "http://proxy.example:8080"]
    let corporate = profile("corporate", ["envVars": seal(ownProxy)])
    let corporateReading = ClaudeCodeEnvironment.read(corporate, wanted: true, key: key)
    check(corporateReading?.conflict == "HTTPS_PROXY" && corporateReading?.entry.wanted == false
            && corporateReading?.holding == false,
          "a proxy of the person's own is theirs, whatever its case, and is left alone")
    let scopedOwn = seal([:])
    let scoped = profile("scoped", ["envVars": scopedOwn,
                                    "scopedEnvVars": ClaudeCredentials.seal(
                                        Data(#"{"acct":{"scope":{"NODE_EXTRA_CA_CERTS":"/mine.pem"}}}"#.utf8),
                                        key: key)!])
    let garbled = profile("garbled", ["envVars": "not sealed at all"])
    let torn = profile("torn", ["envVars": seal(existing)])
    fm.createFile(atPath: torn.appending(path: PoolEnvironment.fileName + ".journal").path, contents: Data())

    // The swap a launcher makes, which needs no key at all.
    func field(_ profile: URL) -> String? { PoolEnvironment.field(in: profile).value }
    func journal(_ entries: [URL: PoolEnvironment.Entry]) {
        var written = PoolEnvironment.Journal()
        for (url, entry) in entries { written.profiles[PoolEnvironment.key(for: url)] = entry }
        PoolEnvironment.writeJournal(written)
    }
    let swap = profile("swap", ["envVars": "P", "other": ["kept": true]])
    journal([swap: PoolEnvironment.Entry(wanted: true, plain: "P", pooled: "Q")])
    PoolEnvironment.settle(beforeOpening: swap) { true }
    check(field(swap) == "Q", "a Claude that wants the lines is given them as it opens")
    let rest = (try? JSONSerialization.jsonObject(with: Data(contentsOf: swap.appending(path: PoolEnvironment.fileName))))
        as? [String: Any]
    check((rest?["other"] as? [String: Bool])?["kept"] == true, "and nothing else in the file changes")
    let mode = (try? fm.attributesOfItem(atPath: swap.appending(path: PoolEnvironment.fileName).path))?[.posixPermissions] as? Int
    check(mode == 0o600, "which stays readable by this user alone")
    PoolEnvironment.settle(beforeOpening: swap) { false }
    check(field(swap) == "P", "a Claude whose relay cannot be started opens without the lines rather than without Claude Code")
    journal([swap: PoolEnvironment.Entry(wanted: false, plain: nil, pooled: "P")])
    var asked = false
    PoolEnvironment.settle(beforeOpening: swap) { asked = true; return true }
    check(field(swap) == nil && rest?["other"] != nil && !asked,
          "lines no longer wanted come out, a field that was not there before goes, and nobody asks after the relay")
    let edited = profile("edited", ["envVars": "edited since"])
    journal([edited: PoolEnvironment.Entry(wanted: true, plain: "P", pooled: "Q")])
    PoolEnvironment.settle(beforeOpening: edited) { true }
    check(field(edited) == "edited since", "an environment changed since Graft read it is left for Graft to read again")
    let tornSwap = profile("tornSwap", ["envVars": "P"])
    fm.createFile(atPath: tornSwap.appending(path: PoolEnvironment.fileName + ".journal").path, contents: Data())
    journal([tornSwap: PoolEnvironment.Entry(wanted: true, plain: "P", pooled: "Q")])
    PoolEnvironment.settle(beforeOpening: tornSwap) { true }
    try? fm.removeItem(at: tornSwap.appending(path: PoolEnvironment.fileName + ".journal"))
    check(field(tornSwap) == "P", "and so is one Claude was part way through writing")

    // What removing Graft runs, as `graft-launch --stop-sharing`, with no key.
    let leftClosed = profile("leftClosed", ["envVars": "Q"])
    let leftOpen = profile("leftOpen", ["envVars": "Q2"])
    let leftEdited = profile("leftEdited", ["envVars": "edited since"])
    journal([leftClosed: PoolEnvironment.Entry(wanted: true, plain: "P", pooled: "Q"),
             leftOpen: PoolEnvironment.Entry(wanted: true, plain: nil, pooled: "Q2"),
             leftEdited: PoolEnvironment.Entry(wanted: true, plain: "P", pooled: "Q3")])
    let stillHeld = PoolEnvironment.takeOutLines { PoolEnvironment.key(for: $0) == PoolEnvironment.key(for: leftOpen) }
    check(field(leftClosed) == "P", "removing Graft gives a closed Claude back what it held before sharing")
    check(field(leftOpen) == "Q2" && field(leftEdited) == "edited since"
            && Set(stillHeld) == [PoolEnvironment.key(for: leftOpen), PoolEnvironment.key(for: leftEdited)],
          "and leaves an open one, and one changed since Graft read it, saying both may still point at the relay")
    check(PoolEnvironment.readJournal().profiles.values.allSatisfy { !$0.wanted },
          "while nothing is left wanting the lines, so a launcher left behind puts none back")
    let remembered = PoolEnvironment.readJournal()
    try? fm.removeItem(at: PoolEnvironment.journalFile)
    let stillOpen = PoolEnvironment.takeOutLines(remembered) { _ in false }
    check(field(leftOpen) == nil && stillOpen == [PoolEnvironment.key(for: leftEdited)]
            && !fm.fileExists(atPath: PoolEnvironment.journalFile.path),
          "a journal remembered after a zap took the file still serves, and is not written back")

    // A whole pass, as Graft runs it.
    PoolEnvironment.writeJournal(PoolEnvironment.Journal())
    let closed = profile("closed", ["envVars": seal(existing)])
    let opened = profile("open", ["envVars": seal(existing)])
    var states = ClaudeCodeEnvironment.settle(wanted: [closed: true, opened: true], key: key, relay: "/relay",
                                              relayReady: true, running: { $0 == opened })
    check(states[PoolEnvironment.key(for: closed)] == .on && variables(field(closed)) == existing.merging(lines) { $1 },
          "a closed Claude is given the lines straight away")
    check(states[PoolEnvironment.key(for: opened)] == .waiting && variables(field(opened)) == existing,
          "an open one is left alone until it next starts, and says so")
    check(PoolEnvironment.readJournal().relay == "/relay"
            && PoolEnvironment.readJournal().profiles[PoolEnvironment.key(for: opened)]?.wanted == true,
          "which is the launcher's to do, from what Graft left it")
    states = ClaudeCodeEnvironment.settle(wanted: [:], key: key, relay: "/relay", relayReady: true,
                                          running: { _ in false })
    check(states[PoolEnvironment.key(for: closed)] == .off && states[PoolEnvironment.key(for: opened)] == .off
            && variables(field(closed)) == existing && variables(field(opened)) == existing,
          "a Claude that stops borrowing has its own environment back, exactly")
    check(PoolEnvironment.readJournal().profiles.isEmpty, "and nothing is left for a launcher to do")
    states = ClaudeCodeEnvironment.settle(wanted: [closed: true], key: key, relay: nil, relayReady: false,
                                          running: { _ in false })
    check(states[PoolEnvironment.key(for: closed)] == .waiting && variables(field(closed)) == existing,
          "with no relay to send it to, a Claude is not pointed at one")
    _ = ClaudeCodeEnvironment.settle(wanted: [:], key: key, relay: nil, relayReady: false, running: { _ in false })

    // A value of the person's own set beside the lines after they went in:
    // the line of Graft's that is left is still Graft's, and still keeps the
    // relay up while that Claude is open.
    let ownCertificate = ["NODE_EXTRA_CA_CERTS": "/mine.pem"]
    let beside = profile("beside", ["envVars": seal(existing.merging(ownCertificate) { $1 }
        .merging([PoolEnvironment.proxyName: PoolEnvironment.proxyValue]) { $1 })])
    let besideReading = ClaudeCodeEnvironment.read(beside, wanted: true, key: key)
    check(besideReading?.holding == true && besideReading?.conflict == "NODE_EXTRA_CA_CERTS"
            && variables(besideReading?.entry.plain) == existing.merging(ownCertificate) { $1 },
          "a line of Graft's beside a certificate of the person's own is still Graft's to take out")
    states = ClaudeCodeEnvironment.settle(wanted: [beside: true], key: key, relay: "/relay", relayReady: true,
                                          running: { $0 == beside })
    check(states[PoolEnvironment.key(for: beside)] == .conflict("NODE_EXTRA_CA_CERTS", holding: true)
            && states[PoolEnvironment.key(for: beside)]?.holdsLines == true
            && PoolEnvironment.readJournal().profiles[PoolEnvironment.key(for: beside)] != nil,
          "and while that Claude is open it says why it is not shared and keeps the relay up")
    states = ClaudeCodeEnvironment.settle(wanted: [:], key: key, relay: "/relay", relayReady: true,
                                          running: { PoolEnvironment.key(for: $0) == PoolEnvironment.key(for: beside) })
    check(states[PoolEnvironment.key(for: beside)] == .leaving,
          "even once nothing is lent to it any more")
    states = ClaudeCodeEnvironment.settle(wanted: [beside: true], key: key, relay: "/relay", relayReady: true,
                                          running: { _ in false })
    check(states[PoolEnvironment.key(for: beside)] == .conflict("NODE_EXTRA_CA_CERTS", holding: false)
            && variables(field(beside)) == existing.merging(ownCertificate) { $1 },
          "once it closes the proxy comes out and the person's certificate stays")
    let lone = profile("lone", ["envVars": seal(existing.merging(
        [PoolEnvironment.proxyName: PoolEnvironment.proxyValue]) { $1 })])
    states = ClaudeCodeEnvironment.settle(wanted: [lone: false], key: key, relay: "/relay", relayReady: true,
                                          running: { $0 == lone })
    check(states[PoolEnvironment.key(for: lone)] == .leaving,
          "a proxy of Graft's left alone after the certificate was deleted still counts as pointing at the relay")
    states = ClaudeCodeEnvironment.settle(wanted: [lone: false], key: key, relay: "/relay", relayReady: true,
                                          running: { _ in false })
    check(states[PoolEnvironment.key(for: lone)] == .off && variables(field(lone)) == existing,
          "and comes out when that Claude closes, though no finished value matched it")
    _ = profile("lone", ["envVars": seal(existing.merging(
        [PoolEnvironment.proxyName: PoolEnvironment.proxyValue]) { $1 })])
    states = ClaudeCodeEnvironment.settle(wanted: [lone: true], key: key, relay: "/relay", relayReady: true,
                                          running: { _ in false })
    check(states[PoolEnvironment.key(for: lone)] == .on && variables(field(lone)) == existing.merging(lines) { $1 },
          "while a Claude still borrowing has the pair made whole")
    _ = ClaudeCodeEnvironment.settle(wanted: [:], key: key, relay: nil, relayReady: false, running: { _ in false })

    // A copy Claude made of the lines for one folder, which it lays over the
    // profile-wide ones and which would otherwise outlive them.
    func scopedField(_ object: [String: Any]) -> String {
        ClaudeCredentials.seal(try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), key: key)!
    }
    func scopedVariables(_ profile: URL) -> [String: Any]? {
        let outer = (try? JSONSerialization.jsonObject(
            with: Data(contentsOf: profile.appending(path: PoolEnvironment.fileName)))) as? [String: Any]
        return (outer?[PoolEnvironment.scopedField] as? String)
            .flatMap { ClaudeCredentials.unseal($0, key: key) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    let copiedScopes: [String: Any] = ["acct": [":machine:builtin_local": lines.merging(["FOO": "bar"]) { $1 },
                                                "builtin_local": ["OWN": "1"]]]
    let copied = profile("copied", ["envVars": seal(existing), "scopedEnvVars": scopedField(copiedScopes)])
    check(ClaudeCodeEnvironment.holdsLines(copied, key: key),
          "lines copied into a folder's own environment still point Claude Code at the relay")
    states = ClaudeCodeEnvironment.settle(wanted: [copied: false], key: key, relay: "/relay", relayReady: true,
                                          running: { $0 == copied })
    check(states[PoolEnvironment.key(for: copied)] == .leaving
            && PoolEnvironment.readJournal().profiles[PoolEnvironment.key(for: copied)] != nil,
          "so a Claude holding them that way keeps the relay, until it closes")
    states = ClaudeCodeEnvironment.settle(wanted: [copied: false], key: key, relay: "/relay", relayReady: true,
                                          running: { _ in false })
    let scopesAfter = scopedVariables(copied)?["acct"] as? [String: [String: String]]
    check(states[PoolEnvironment.key(for: copied)] == .off
            && scopesAfter?[":machine:builtin_local"] == ["FOO": "bar"]
            && scopesAfter?["builtin_local"] == ["OWN": "1"]
            && variables(field(copied)) == existing,
          "and once it closes the copies come out, leaving everything else in every folder as it was")
    _ = ClaudeCodeEnvironment.settle(wanted: [:], key: key, relay: nil, relayReady: false, running: { _ in false })

    let verifier = AccountSignIn.randomToken()
    check(verifier.count == 43 && !verifier.contains { "+/=".contains($0) },
          "a sign-in's secrets are thirty-two random bytes, written the way a URL can carry them")
    let authorize = AccountSignIn.authorizeURL(redirect: "http://localhost:4321/callback", verifier: verifier,
                                               state: "st")
    let query = URLComponents(url: authorize, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func item(_ name: String) -> String? { query.first { $0.name == name }?.value }
    check(authorize.host == "claude.com" && item("scope") == "user:inference user:profile"
            && item("redirect_uri") == "http://localhost:4321/callback" && item("state") == "st"
            && item("client_id") == AccountSignIn.clientID,
          "an account is signed in for model requests and its own usage, back to this Mac")
    let narrow = AccountSignIn.authorizeURL(redirect: "http://localhost:4321/callback", verifier: verifier,
                                            state: "st", scopes: [AccountSignIn.scope])
    check(URLComponents(url: narrow, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "scope" }?.value == "user:inference",
          "and for model requests alone when the wider login is not granted")
    check(AccountSignIn.Failure.refused(400, nil).isOfTheGrant && AccountSignIn.Failure.shortLived.isOfTheGrant
            && !AccountSignIn.Failure.ownAccount.isOfTheGrant && !AccountSignIn.Failure.otherAccount.isOfTheGrant
            && !AccountSignIn.Failure.cancelled.isOfTheGrant && !AccountSignIn.Failure.keychain.isOfTheGrant,
          "only a refusal of what was asked for is asked again for less")
    check(!AccountSignIn.Failure.refused(0, nil).isOfTheGrant && !AccountSignIn.Failure.refused(503, nil).isOfTheGrant
            && !AccountSignIn.Failure.refused(429, nil).isOfTheGrant && AccountSignIn.Failure.refused(403, nil).isOfTheGrant,
          "and no answer at all, or a service in trouble, is not taken for one")
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    check(item("code_challenge") == challenge && item("code_challenge_method") == "S256",
          "and the code that comes back is worth nothing without the secret that stayed here")
    check(!authorize.absoluteString.contains(verifier), "which never leaves this Mac")
    check(AccountSignIn.page("<b>&").contains("&lt;b&gt;&amp;"), "the page the browser comes back to shows text, never markup")

    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    func sources(_ folder: String) -> [String] {
        let directory = repo.appending(path: folder)
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".swift") }
            .compactMap { try? String(contentsOf: directory.appending(path: $0), encoding: .utf8) }
    }
    let everything = sources("Sources/App") + sources("Sources/Relay") + sources("Sources/Shared")
    let named = ["Sources/App", "Sources/Relay", "Sources/Shared"].flatMap { folder in
        ((try? fm.contentsOfDirectory(atPath: repo.appending(path: folder).path)) ?? [])
            .filter { name in
                (try? String(contentsOf: repo.appending(path: folder).appending(path: name), encoding: .utf8))?
                    .contains("ccd-environment-config") == true
            }
    }
    check(!everything.isEmpty && named == ["PoolEnvironment.swift"],
          "Claude's Code environment is named in one place, and only that place writes it")
    let signInSource = sources("Sources/App").first { $0.contains("final class AccountSignIn") } ?? ""
    check(!signInSource.isEmpty && !signInSource.contains("\"refresh_token\""),
          "the refresh token a sign-in returns is never read")
    let notes = sources("Sources/Relay").flatMap { $0.components(separatedBy: "\n") }
        .filter { $0.contains("Diagnostics.note") }
    check(!notes.isEmpty && notes.allSatisfy { !$0.lowercased().contains("token") && !$0.lowercased().contains("bearer") },
          "the relay never writes a login into the diagnostics log")
}

section("Lid Awake")
do {
    check(LidAwake.isSleepDisabled(pmset: "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n"),
          "sleep turned off system-wide reads as staying awake with the lid closed")
    check(!LidAwake.isSleepDisabled(pmset: " SleepDisabled\t\t0\n") && !LidAwake.isSleepDisabled(pmset: "")
            && !LidAwake.isSleepDisabled(pmset: " SleepDisabledX 1\n"),
          "and anything else, an unreadable answer included, reads as normal sleep")
    let battery = LidAwake.powerSummary(batt: "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t72%; discharging")
    let plugged = LidAwake.powerSummary(batt: "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t95%; charged")
    check(battery.onBattery && battery.text == "On battery, 72%" && !plugged.onBattery && plugged.text == "Plugged in, 95%",
          "the power line says where the power comes from and how full the battery is")
    let source = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/App/LidAwake.swift"), encoding: .utf8)) ?? ""
}


section("Hardening")
do {
    func head(_ text: String) -> HTTPHead? { HTTPHead.parse(Data(text.utf8)) }
    check(head("POST /v1/messages HTTP/1.1\r\nHost: api.anthropic.com\r\n\r\n") != nil
            && head("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n") != nil,
          "an ordinary request and answer still parse")
    check(head("POST /v1/messages HTTP/1.1\r\nx: a\n\nGET /api/oauth/profile HTTP/1.1\r\n\r\n") == nil
            && head("POST /v1/messages HTTP/1.1\r\nx: a\rb\r\n\r\n") == nil
            && head("POST /v1/messages HTTP/1.1\r\nx: a\u{0}b\r\n\r\n") == nil,
          "a bare LF, CR or NUL inside a field is refused, so no second request can ride on a lent token")
    check(head("POST /v1/messages HTTP/1.1\r\nx y: a\r\n\r\n") == nil
            && head("POST /v1/messages HTTP/1.1\r\nx: a\r\n folded\r\n\r\n") == nil
            && head("PO ST /v1 HTTP/1.1\r\n\r\n") == nil,
          "field names must be tokens, folded lines are refused, and so is a method that is not a token")
    check(Graft.idOrNil("0d1f-ABC9") != nil && Graft.idOrNil("../../..") == nil && Graft.idOrNil("a/b") == nil
            && Graft.idOrNil("") == nil,
          "an account or organization id read from a transcript never becomes a path")
    check(!PoolEnvironment.isGraftRelay("/tmp/graft-relay")
            && !PoolEnvironment.isGraftRelay("/Applications/Evil.app/Contents/Resources/graft-relay"),
          "a launcher starts no relay that is not inside a TradeEngage Graft bundle")
}



print("\n\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) FAILED")
    exit(1)
}
