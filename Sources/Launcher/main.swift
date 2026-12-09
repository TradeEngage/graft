import Foundation

// Executable of a generated shortcut. It reads the profile description sitting
// beside it in the bundle, re-establishes the links, and opens Claude on that
// profile — or brings forward the Claude already on it. Nothing here is
// interactive; the process exits as soon as it has handed over.

// Run from the cask's uninstall step, with Graft's own copy, while Graft is
// still there to run it from. Nothing else puts back what a borrowing Claude's
// environment held before sharing once Graft is gone.
if CommandLine.arguments.dropFirst().first == "--stop-sharing" {
    let left = PoolEnvironment.takeOutLines(running: Graft.isRunning(profile:))
    for path in left {
        print("still open, or changed since Graft read it: \(path)")
    }
    if CommandLineEnvironment.takeOut() == .refused {
        print("could not be read, so left as it is: \(CommandLineEnvironment.settingsFile.path)")
    }
    exit(0)
}

let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let resources = executable            // .../Contents/MacOS/launcher
    .deletingLastPathComponent()      // .../Contents/MacOS
    .deletingLastPathComponent()      // .../Contents
    .appending(path: "Resources")

let configURL = Bundle.main.url(forResource: "graft", withExtension: "json")
    ?? resources.appending(path: "graft.json")

guard let data = try? Data(contentsOf: configURL),
      let config = try? JSONDecoder().decode(GraftConfig.self, from: data)
else {
    FileHandle.standardError.write(Data("no profile description at \(configURL.path)\n".utf8))
    exit(1)
}

// graft.json is a file anything running as this user can edit; a launcher
// only ever works on a profile folder beside Claude's own.
func isProfileFolder(_ path: String, orMain: Bool) -> Bool {
    let url = URL(fileURLWithPath: path).standardizedFileURL
    guard url.deletingLastPathComponent().path == Graft.applicationSupport.standardizedFileURL.path else { return false }
    if orMain, url.path == Graft.mainProfile.standardizedFileURL.path { return true }
    return Graft.validateFolder(url.lastPathComponent) == nil
}
guard isProfileFolder(config.profileDir, orMain: false),
      config.sourceDir.map({ isProfileFolder($0, orMain: true) }) ?? true else {
    FileHandle.standardError.write(Data("refusing a profile outside \(Graft.applicationSupport.path)\n".utf8))
    exit(1)
}

Graft.run(config)
